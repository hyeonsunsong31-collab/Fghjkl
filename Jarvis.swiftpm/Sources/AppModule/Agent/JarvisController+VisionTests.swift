import KyoraCore
import UIKit
import CoreImage.CIFilterBuiltins
import os

// CI only: compiled into the -D KYORA_CI builds, left out of the iPad's own build.
#if KYORA_CI
/// CI checks of vision, screen sharing and attachments, driven like a user
/// (launch arguments -JarvisVisionTest YES and -JarvisAttachmentTest YES).
extension JarvisController {
    func runVisionTest() {
        Task { @MainActor [weak self] in await self?.visionTestSteps() }
    }

    private func visionTestSteps() async {
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        // 1) A picture with Korean and English text, a QR code and colours, understood on device.
        if let image = VisionTestImage.make() {
            let box = ImageBox(image)
            let summary = await Task.detached { VisionEngine.analyze(cgImage: box.image, source: "image") }.value
            let text = summary.allText.replacingOccurrences(of: "\n", with: " ")
            let codes = summary.barcodes.joined(separator: " | ")
            let colours = summary.colors.joined(separator: ",")
            let labels = summary.labels.prefix(4).map { $0.name }.joined(separator: ",")
            Log.agent.info("Vision test: text='\(text, privacy: .public)' codes='\(codes, privacy: .public)' colours=\(colours, privacy: .public) labels=\(labels, privacy: .public)")
        }
        // 2) "What's on my screen?" reads Kyora's own screen.
        let reply1 = await self.ask("what's on my screen")
        Log.agent.info("Vision test: screen reply='\(String(reply1.prefix(200)), privacy: .public)'")
        // 3) Screen sharing during the conversation (window snapshots in CI: no system prompt).
        let shareStarted = Date()
        _ = await self.ask("share my screen")
        // A frame of the shared screen understood after sharing began (simulators read slowly).
        var live = false
        for _ in 0..<200 {
            if let latest = self.screenShare.latest, latest.date > shareStarted { live = true; break }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        let sharing = self.screenShare.isSharing
        let watching = self.screenShare.watchingScreenshots
        Log.agent.info("Vision test: sharing=\(sharing, privacy: .public) live=\(live, privacy: .public) watching=\(watching, privacy: .public)")
        _ = await self.ask("stop sharing")
        Log.agent.info("Vision test: stopped=\(!self.screenShare.isSharing, privacy: .public)")
        // 4) The camera: the simulator has none, so Kyora must say so (not fail silently).
        let reply2 = await self.ask("what do you see?")
        Log.agent.info("Vision test: camera reply='\(String(reply2.prefix(200)), privacy: .public)'")
        // 5) The self-check: everything Kyora depends on, repaired where possible.
        let spoken = await self.ask("run a self check")
        let report: String = lastReport(after: 0)
        let lines: Int = report.split(separator: "\n").count
        Log.agent.info("Vision test: self-check lines=\(lines, privacy: .public) spoken='\(String(spoken.prefix(160)), privacy: .public)'")
    }

    func runAttachmentTest() {
        Task { @MainActor [weak self] in await self?.attachmentTestSteps() }
    }

    private func attachmentTestSteps() async {
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        let files = AttachmentTestFiles.make()
        self.attach(urls: files.questionFiles)
        await self.waitForReading()
        for a in self.attachments {
            let summary = a.content?.summary ?? "unread"
            let excerpt = SceneSummary.excerpt(a.content?.text ?? "", 140)
            Log.agent.info("Attachment test: \(a.name, privacy: .public) → \(summary, privacy: .public) | \(excerpt, privacy: .public)")
        }
        let reply = await self.ask("what's in these files?")
        Log.agent.info("Attachment test: reply='\(SceneSummary.excerpt(reply, 300), privacy: .public)'")
        // Work on a file goes to the studio: an INI file converted to JSON.
        self.attach(urls: [files.ini])
        await self.waitForReading()
        _ = await self.ask("convert this to json")
        var converted = false
        var name = "none"
        var json = ""
        for _ in 0..<100 {
            if let d = StudioController.shared.delivery, d.title.hasSuffix(".json") {
                name = d.title
                json = (try? String(contentsOf: d.url, encoding: .utf8)) ?? ""
                converted = json.contains("\"width\"") && json.contains("800")
                break
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        Log.agent.info("Attachment test: converted=\(converted, privacy: .public) file=\(name, privacy: .public) json=\(SceneSummary.excerpt(json, 120), privacy: .public)")
    }

    /// Submit like the user and return Kyora's reply (waits up to 30 s).
    private func ask(_ text: String) async -> String {
        let before = messages.count
        submit(text, modality: .text)
        // Up to 90 s: reading a screen on the CI simulator's virtual GPU took 13 s in one run
        // and 42 s in another.
        for _ in 0..<450 {
            try? await Task.sleep(nanoseconds: 200_000_000)
            let replies: [ChatMessage] = messages.dropFirst(before).filter { (m: ChatMessage) -> Bool in Self.isFinishedReply(m) }
            if let last = replies.last, !busy { return last.text }
        }
        let last: ChatMessage? = messages.dropFirst(before).last(where: { (m: ChatMessage) -> Bool in m.role == .assistant })
        return last?.text ?? ""
    }

    private static func isFinishedReply(_ m: ChatMessage) -> Bool {
        m.role == .assistant && !m.isStreaming && !m.text.isEmpty
    }

    /// The latest self-check report among the messages after the first `start`.
    private func lastReport(after start: Int) -> String {
        for m in messages.dropFirst(start).reversed() where m.role == .assistant {
            if m.text.hasPrefix("Self-check:") { return m.text }
        }
        return ""
    }

    private func waitForReading() async {
        for _ in 0..<150 {
            if !attachments.contains(where: { $0.state == .reading }) { return }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
    }
}

/// A test picture: English and Korean text, a QR code and a red circle on white.
enum VisionTestImage {
    @MainActor
    static func make() -> CGImage? {
        let size = CGSize(width: 1000, height: 640)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            UIColor(red: 0.86, green: 0.1, blue: 0.1, alpha: 1).setFill()
            ctx.cgContext.fillEllipse(in: CGRect(x: 700, y: 330, width: 240, height: 240))
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 66), .foregroundColor: UIColor.black]
            ("JARVIS VISION 42" as NSString).draw(at: CGPoint(x: 40, y: 50), withAttributes: attributes)
            ("안녕하세요 쿄라" as NSString).draw(at: CGPoint(x: 40, y: 150), withAttributes: attributes)
            if let qr = qr("https://example.com/jarvis") { qr.draw(in: CGRect(x: 60, y: 290, width: 300, height: 300)) }
        }
        return image.cgImage
    }

    static func qr(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cg = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// Sample files for the attachment test: text, Word, PDF, a picture with text, and settings.
enum AttachmentTestFiles {
    struct Files {
        var questionFiles: [URL]
        var ini: URL
    }

    @MainActor
    static func make() -> Files {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("jarvis-attachment-test-\(Int(Date().timeIntervalSince1970))")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func write(_ name: String, _ data: Data) -> URL {
            let url = folder.appendingPathComponent(name)
            try? data.write(to: url)
            return url
        }
        let notes = write("notes.txt", Data("Meeting at 3 pm with the design team.\nBudget: 1200 dollars.\n".utf8))
        let documentXML = """
        <?xml version="1.0" encoding="UTF-8"?><w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>\
        <w:p><w:r><w:t>Quarterly report</w:t></w:r></w:p><w:p><w:r><w:t>Sales rose 12 percent.</w:t></w:r></w:p></w:body></w:document>
        """
        let docx = ZipArchive.build([
            ZipArchive.Item(path: "[Content_Types].xml", data: Array("<?xml version=\"1.0\"?><Types/>".utf8)),
            ZipArchive.Item(path: "word/document.xml", data: Array(documentXML.utf8)),
        ])
        let word = write("report.docx", Data(docx))
        let pdfRenderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        let pdfData = pdfRenderer.pdfData { ctx in
            ctx.beginPage()
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 28)]
            ("PDF CONTENT 7" as NSString).draw(at: CGPoint(x: 72, y: 100), withAttributes: attributes)
            ("A second line of the document." as NSString).draw(at: CGPoint(x: 72, y: 150), withAttributes: attributes)
        }
        let pdf = write("doc.pdf", pdfData)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 900, height: 300), format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 900, height: 300))
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 72), .foregroundColor: UIColor.black]
            ("HELLO ATTACHMENT" as NSString).draw(at: CGPoint(x: 40, y: 100), withAttributes: attributes)
        }
        let png = write("picture.png", picture.pngData() ?? Data())
        let ini = write("settings.ini", Data("[display]\nwidth=800\nheight=600\n".utf8))
        return Files(questionFiles: [notes, word, pdf, png], ini: ini)
    }
}
#endif
