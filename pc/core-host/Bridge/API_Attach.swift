import Foundation

// Files sent with a message and what a picture, the camera or the shared screen shows:
// - `attach.read`: Chat/AttachmentReader.swift's reading, here in the Core process (same code for
//   office documents, text and code, programs, archives and ROMs). Pictures, PDFs, recordings and
//   videos need the PC's platform (vision, PDF text, ffmpeg + whisper): `needs` names which, and
//   the app reads those itself.
// - `attach.describe`: AttachmentAnswer (Chat/AttachmentReader.swift), answering about files
//   without a language model.
// - Core AttachmentRouting and SceneSummary, and FingerCounter for hand landmarks.

/// What Kyora understood from one attached file (AttachmentContent).
struct AttachmentContentDTO: Codable {
    var kindName: String
    var category: String
    /// One line for the chat ("PDF, 12 pages").
    var summary: String
    /// The contents for the language model (trimmed to fit when used).
    var text: String
    /// For pictures: what was seen (to describe it in either language).
    var scene: SceneSummary?
}

enum AttachmentFileReader {
    static func size(of url: URL) -> Int {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else { return 0 }
        if let n = attributes[.size] as? NSNumber { return n.intValue }
        return (attributes[.size] as? Int) ?? 0
    }

    static func readBytes(_ url: URL, max: Int) -> [UInt8]? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        // nil from read(upToCount:) is the end of the file: an empty file reads as no bytes.
        do { return [UInt8](try handle.read(upToCount: max) ?? Data()) } catch { return nil }
    }

    /// AttachmentReader.read without the platform branches.
    static func read(_ url: URL, name: String) -> HostState.ReadResult {
        let ext = (name as NSString).pathExtension.lowercased()
        let size = size(of: url)
        let head = readBytes(url, max: 1 << 20) ?? []
        let kind = FileKind.detect(head, filename: name)
        let dto = HostState.KindDTO(id: kind.id, name: kind.name, category: kind.category.rawValue, ext: kind.ext, isText: kind.isText)
        func result(_ content: AttachmentContentDTO?, needs: String? = nil) -> HostState.ReadResult {
            HostState.ReadResult(kind: dto, size: size, content: content, needs: needs)
        }
        switch kind.category {
        case .image where ext != "svg": return result(nil, needs: "image")
        case .audio: return result(nil, needs: "audio")
        case .video: return result(nil, needs: "video")
        default: break
        }
        if kind.id == "pdf" || ext == "pdf" { return result(nil, needs: "pdf") }
        if DocumentText.supported.contains(ext), let bytes = readBytes(url, max: 80 << 20), let text = DocumentText.extract(bytes, ext: ext) {
            let lines = text.split(separator: "\n").count
            return result(AttachmentContentDTO(kindName: kind.name, category: FileKind.Category.document.rawValue, summary: "\(kind.name), \(lines) lines", text: text))
        }
        if kind.isText || FileKind.textExtensions.contains(ext) || FileKind.codeExtensions.contains(ext) || FileKind.dataExtensions.contains(ext),
           let bytes = readBytes(url, max: 8 << 20), let text = TextSniffer.decode(bytes) {
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false).count
            return result(AttachmentContentDTO(kindName: kind.name, category: kind.category.rawValue, summary: "\(kind.name), \(lines) lines", text: text))
        }
        // Programs, archives, ROMs and anything else: what it is and what is inside.
        let bytes = size <= (96 << 20) ? (readBytes(url, max: 96 << 20) ?? head) : head
        let report = BinaryInspector.report(bytes, filename: name)
        let sizeText = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
        return result(AttachmentContentDTO(kindName: kind.name, category: kind.category.rawValue, summary: "\(kind.name), \(sizeText)", text: report))
    }

    /// AttachmentAnswer.describe: what each file is and what it holds, without a language model.
    static func describe(_ files: [HostState.DescribeFile], question: String, korean: Bool) -> String {
        let lower = question.lowercased()
        let full: Bool = ["read", "읽어", "전체", "full", "whole", "all of it"].contains { lower.contains($0) }
        let limit = full ? 1200 : 300
        var parts: [String] = []
        for f in files {
            guard let content = f.content else {
                parts.append(korean ? "\(f.name): 읽지 못했습니다." : "\(f.name): I couldn't read it.")
                continue
            }
            var body: String
            if let scene = content.scene {
                body = scene.sentence(korean: korean)
            } else {
                body = SceneSummary.excerpt(content.text, limit)
            }
            if body.isEmpty { body = korean ? "(내용 없음)" : "(empty)" }
            parts.append("📎 \(f.name) — \(content.summary)\n\(body)")
        }
        let head: String
        if korean {
            head = files.count == 1 ? "첨부하신 파일입니다." : "첨부하신 파일 \(files.count)개입니다."
        } else {
            head = files.count == 1 ? "Here's what the file holds, sir." : "Here's what the \(files.count) files hold, sir."
        }
        return head + "\n" + parts.joined(separator: "\n\n")
    }
}

extension HostState {
    struct KindDTO: Codable { var id: String; var name: String; var category: String; var ext: String; var isText: Bool }
    struct ReadParams: Codable { var path: String; var name: String? }
    /// `needs`: what the app reads itself ("image", "pdf", "audio", "video"); nil when `content` is complete.
    struct ReadResult: Codable { var kind: KindDTO; var size: Int; var content: AttachmentContentDTO?; var needs: String? }
    struct SniffParams: Codable { var bytes: Blob; var filename: String? }
    struct DecodeTextParams: Codable { var bytes: Blob }
    struct InspectParams: Codable { var bytes: Blob; var filename: String }
    struct DocumentParams: Codable { var bytes: Blob; var ext: String; var limit: Int? }
    struct OptionalStringResult: Codable { var value: String? }
    struct RouteParams: Codable { var text: String; var kinds: [String] }
    struct DefaultRequestParams: Codable { var korean: Bool; var count: Int }
    struct DescribeFile: Codable { var name: String; var content: AttachmentContentDTO? }
    struct DescribeParams: Codable { var files: [DescribeFile]; var question: String; var korean: Bool }
    struct FormatParams: Codable { var text: String }
    struct SceneParams: Codable { var scene: SceneSummary; var korean: Bool? }
    struct ExcerptParams: Codable { var text: String; var limit: Int }
    struct ColorParams: Codable { var r: Double; var g: Double; var b: Double }
    struct ThumbDTO: Codable { var tip: Point2; var ip: Point2; var mp: Point2 }
    struct FingerDTO: Codable { var tip: Point2; var pip: Point2; var mcp: Point2 }
    struct HandDTO: Codable { var wrist: Point2; var thumb: ThumbDTO; var fingers: [FingerDTO] }
    struct FingersParams: Codable { var hands: [HandDTO] }
    struct FingersResult: Codable { var total: Int; var perHand: [Int] }
    /// A picture's colour samples, r, g, b (0…1) one after another (VisionEngine.palette's 24 × 24).
    struct PaletteParams: Codable { var rgb: [Double] }
    struct PaletteResult: Codable { var colors: [String]; var brightness: Double }
    struct IntResult: Codable { var value: Int }

    func registerAttach() {
        rpc.on("attach.read", .pure) { (p: ReadParams) -> ReadResult in
            let url = URL(fileURLWithPath: p.path)
            return AttachmentFileReader.read(url, name: p.name ?? url.lastPathComponent)
        }
        rpc.on("attach.sniff", .pure) { (p: SniffParams) -> KindDTO in
            let k = FileKind.detect(p.bytes.bytes, filename: p.filename ?? "")
            return KindDTO(id: k.id, name: k.name, category: k.category.rawValue, ext: k.ext, isText: k.isText)
        }
        rpc.on("attach.decodeText", .pure) { (p: DecodeTextParams) in OptionalStringResult(value: TextSniffer.decode(p.bytes.bytes)) }
        rpc.on("attach.inspect", .pure) { (p: InspectParams) in StringResult(value: BinaryInspector.report(p.bytes.bytes, filename: p.filename)) }
        rpc.on("attach.document", .pure) { (p: DocumentParams) in
            OptionalStringResult(value: DocumentText.extract(p.bytes.bytes, ext: p.ext, limit: p.limit ?? 60_000))
        }
        rpc.on("attach.route", .pure) { (p: RouteParams) -> StringResult in
            let kinds = p.kinds.compactMap { FileKind.Category(rawValue: $0) }
            switch AttachmentRouting.route(text: p.text, kinds: kinds) {
            case .studio: return StringResult(value: "studio")
            case .conversation: return StringResult(value: "conversation")
            }
        }
        rpc.on("attach.defaultRequest", .pure) { (p: DefaultRequestParams) in
            StringResult(value: AttachmentRouting.defaultRequest(korean: p.korean, count: p.count))
        }
        rpc.on("attach.targetFormat", .pure) { (p: FormatParams) in OptionalStringResult(value: AttachmentRouting.targetFormat(in: p.text)) }
        rpc.on("attach.describe", .pure) { (p: DescribeParams) in
            StringResult(value: AttachmentFileReader.describe(p.files, question: p.question, korean: p.korean))
        }

        rpc.on("vision.sentence", .pure) { (p: SceneParams) in StringResult(value: p.scene.sentence(korean: p.korean ?? false)) }
        rpc.on("vision.readOut", .pure) { (p: SceneParams) in StringResult(value: p.scene.readOut(korean: p.korean ?? false)) }
        rpc.on("vision.fingerAnswer", .pure) { (p: SceneParams) in StringResult(value: p.scene.fingerAnswer(korean: p.korean ?? false)) }
        rpc.on("vision.colorAnswer", .pure) { (p: SceneParams) in StringResult(value: p.scene.colorAnswer(korean: p.korean ?? false)) }
        rpc.on("vision.contextText", .pure) { (p: SceneParams) in StringResult(value: p.scene.contextText()) }
        rpc.on("vision.isEmpty", .pure) { (p: SceneParams) in BoolResult(value: p.scene.isEmpty) }
        rpc.on("vision.excerpt", .pure) { (p: ExcerptParams) in StringResult(value: SceneSummary.excerpt(p.text, p.limit)) }
        rpc.on("vision.colorName", .pure) { (p: ColorParams) in StringResult(value: SceneSummary.colorName(r: p.r, g: p.g, b: p.b)) }
        rpc.on("vision.fingers", .pure) { (p: FingersParams) -> FingersResult in
            let counts = p.hands.map { h in
                FingerCounter.count(FingerCounter.Hand(wrist: h.wrist, thumb: (tip: h.thumb.tip, ip: h.thumb.ip, mp: h.thumb.mp),
                                                       fingers: h.fingers.map { (tip: $0.tip, pip: $0.pip, mcp: $0.mcp) }))
            }
            return FingersResult(total: counts.reduce(0, +), perHand: counts)
        }
        // VisionEngine.summarize: the samples' colour names, those in at least 12 % of them (three at most,
        // most common first), and the mean luminance.
        rpc.on("vision.palette", .pure) { (p: PaletteParams) -> PaletteResult in
            let n = p.rgb.count / 3
            guard n > 0 else { return PaletteResult(colors: [], brightness: 0.5) }
            var counts: [String: Int] = [:]
            var light: Double = 0
            for i in 0..<n {
                let r = p.rgb[i * 3], g = p.rgb[i * 3 + 1], b = p.rgb[i * 3 + 2]
                counts[SceneSummary.colorName(r: r, g: g, b: b), default: 0] += 1
                light += 0.2126 * r + 0.7152 * g + 0.0722 * b
            }
            let names = counts.sorted { $0.value > $1.value }.filter { Double($0.value) / Double(n) >= 0.12 }.prefix(3).map(\.key)
            return PaletteResult(colors: Array(names), brightness: light / Double(n))
        }
    }
}
