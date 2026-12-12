import KyoraCore
import Foundation
import PDFKit
import UIKit
import AVFoundation
import Speech
import os

/// What Kyora understood from one attached file.
struct AttachmentContent: Equatable {
    var kindName: String
    var category: FileKind.Category
    /// One line for the chat ("PDF, 12 pages").
    var summary: String
    /// The contents for the language model (trimmed to fit when used).
    var text: String
    /// For pictures: what Vision saw (to describe it in either language).
    var scene: SceneSummary?
}

/// A file sent together with a message.
struct ChatAttachment: Identifiable, Equatable {
    enum State: Equatable { case reading, ready, failed(String) }
    let id = UUID()
    var url: URL
    var name: String
    var size: Int
    var state: State = .reading
    var content: AttachmentContent?

    var category: FileKind.Category { content?.category ?? .binary }
    var sizeText: String { ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file) }

    /// "notes.txt (Plain text, 3 lines): Meeting at 3 pm…" — for the conversation context.
    func contextText(limit: Int) -> String {
        guard let content else { return "File \(name) (\(sizeText)): not read yet" }
        let body = content.text.count > limit ? String(content.text.prefix(limit)) + "…" : content.text
        return "File \(name) (\(content.summary)):\n" + body
    }
}

/// Reads any attached file on device: pictures (Vision), PDFs (text, or OCR for scans), office
/// documents and e-books, text and code, audio (speech to text), video (frames and speech), and
/// programs, archives and ROMs (inspected). Runs off the main thread.
enum AttachmentReader {
    static func read(_ url: URL) async -> AttachmentContent {
        let name = url.lastPathComponent
        let ext = url.pathExtension.lowercased()
        let size = ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? Int) ?? 0
        let head = readBytes(url, max: 1 << 20) ?? []
        let kind = FileKind.detect(head, filename: name)
        switch kind.category {
        case .image where ext != "svg":
            return image(url, kind: kind)
        case .audio:
            return await audio(url, kind: kind)
        case .video:
            return await video(url, kind: kind)
        default:
            break
        }
        if kind.id == "pdf" || ext == "pdf" { return pdf(url, kind: kind) }
        if DocumentText.supported.contains(ext), let bytes = readBytes(url, max: 80 << 20), let text = DocumentText.extract(bytes, ext: ext) {
            let lines = text.split(separator: "\n").count
            return AttachmentContent(kindName: kind.name, category: .document, summary: "\(kind.name), \(lines) lines", text: text)
        }
        if kind.isText || FileKind.textExtensions.contains(ext) || FileKind.codeExtensions.contains(ext) || FileKind.dataExtensions.contains(ext),
           let bytes = readBytes(url, max: 8 << 20), let text = TextSniffer.decode(bytes) {
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false).count
            return AttachmentContent(kindName: kind.name, category: kind.category, summary: "\(kind.name), \(lines) lines", text: text)
        }
        // Programs, archives, ROMs and anything else: what it is and what is inside.
        let bytes = size <= (96 << 20) ? (readBytes(url, max: 96 << 20) ?? head) : head
        let report = BinaryInspector.report(bytes, filename: name)
        let sizeText = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
        return AttachmentContent(kindName: kind.name, category: kind.category, summary: "\(kind.name), \(sizeText)", text: report)
    }

    static func readBytes(_ url: URL, max: Int) -> [UInt8]? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: max) else { return nil }
        return [UInt8](data)
    }

    // MARK: Pictures

    private static func image(_ url: URL, kind: FileKind) -> AttachmentContent {
        guard let picture = UIImage(contentsOfFile: url.path), let scene = VisionEngine.analyze(image: picture, source: "image") else {
            return AttachmentContent(kindName: kind.name, category: .image, summary: kind.name, text: "A picture I could not open.")
        }
        let w = Int(picture.size.width * picture.scale), h = Int(picture.size.height * picture.scale)
        var text = scene.sentence(korean: false)
        if !scene.textLines.isEmpty { text += "\nText in the picture:\n" + scene.allText }
        if !scene.barcodes.isEmpty { text += "\nCodes: " + scene.barcodes.joined(separator: " | ") }
        return AttachmentContent(kindName: kind.name, category: .image, summary: "\(kind.name), \(w)×\(h)", text: text, scene: scene)
    }

    // MARK: PDF

    private static func pdf(_ url: URL, kind: FileKind) -> AttachmentContent {
        guard let document = PDFDocument(url: url) else {
            return AttachmentContent(kindName: "PDF document", category: .document, summary: "PDF (unreadable)", text: "A PDF I could not open (it may be locked).")
        }
        let pages = document.pageCount
        var parts: [String] = []
        var total = 0
        for i in 0..<min(pages, 60) {
            guard let page = document.page(at: i), let text = page.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { continue }
            parts.append("— page \(i + 1) —\n" + text)
            total += text.count
            if total > 80_000 { break }
        }
        var scanned = false
        if parts.isEmpty {
            // A scan: read the first pages with OCR.
            scanned = true
            for i in 0..<min(pages, 4) {
                guard let page = document.page(at: i) else { continue }
                let bounds = page.bounds(for: .mediaBox)
                let scale: CGFloat = 1600 / max(bounds.width, bounds.height, 1)
                let picture = page.thumbnail(of: CGSize(width: bounds.width * scale, height: bounds.height * scale), for: .mediaBox)
                if let scene = VisionEngine.analyze(image: picture, source: "image"), !scene.textLines.isEmpty {
                    parts.append("— page \(i + 1) (scanned) —\n" + scene.allText)
                }
            }
        }
        let summary = "PDF, \(pages) page\(pages == 1 ? "" : "s")" + (scanned ? ", scanned" : "")
        return AttachmentContent(kindName: "PDF document", category: .document, summary: summary,
                                 text: parts.isEmpty ? "No readable text." : parts.joined(separator: "\n\n"))
    }

    // MARK: Audio and video

    private static func duration(_ url: URL) async -> Double {
        let asset = AVURLAsset(url: url)
        guard let time = try? await asset.load(.duration) else { return 0 }
        let secs = CMTimeGetSeconds(time)
        return secs.isFinite ? secs : 0
    }

    static func clock(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    private static func audio(_ url: URL, kind: FileKind) async -> AttachmentContent {
        let length = await duration(url)
        let transcript = await transcribe(url, timeout: max(30, length * 1.5))
        let text = transcript.map { "Transcript:\n" + $0 } ?? "No speech recognised (or speech recognition is off)."
        return AttachmentContent(kindName: kind.name, category: .audio, summary: "\(kind.name), \(clock(length))", text: text)
    }

    private static func video(_ url: URL, kind: FileKind) async -> AttachmentContent {
        let asset = AVURLAsset(url: url)
        let length = await duration(url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1280, height: 1280)
        var parts: [String] = []
        for fraction in [0.1, 0.5, 0.9] where length > 0 {
            let time = CMTime(seconds: length * fraction, preferredTimescale: 600)
            guard let frame = try? await generator.image(at: time).image else { continue }
            let scene = VisionEngine.analyze(cgImage: frame, source: "image")
            parts.append("At \(clock(length * fraction)): " + scene.sentence(korean: false))
        }
        if let transcript = await transcribe(url, timeout: max(30, length * 1.5)) { parts.append("Speech:\n" + transcript) }
        return AttachmentContent(kindName: kind.name, category: .video, summary: "\(kind.name), \(clock(length))",
                                 text: parts.isEmpty ? "A video I could not read." : parts.joined(separator: "\n"))
    }

    /// On-device speech to text for a recording (English or Korean, whichever recognises more).
    private static func transcribe(_ url: URL, timeout: Double) async -> String? {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else { return nil }
        let preferKorean = Locale.preferredLanguages.first?.hasPrefix("ko") ?? false
        let locales = preferKorean ? ["ko-KR", "en-US"] : ["en-US", "ko-KR"]
        var best: String?
        for id in locales {
            guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: id)), recognizer.isAvailable else { continue }
            if let text = await recognize(url, with: recognizer, timeout: timeout), text.count > (best?.count ?? 0) { best = text }
            if let b = best, b.count > 40 { break }
        }
        return best
    }

    private static func recognize(_ url: URL, with recognizer: SFSpeechRecognizer, timeout: Double) async -> String? {
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = false
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        request.addsPunctuation = true
        return await withCheckedContinuation { (c: CheckedContinuation<String?, Never>) in
            let once = OnceFlag()
            let task = recognizer.recognitionTask(with: request) { @Sendable result, error in
                if let result, result.isFinal {
                    if once.claim() { c.resume(returning: result.bestTranscription.formattedString) }
                } else if error != nil {
                    if once.claim() { c.resume(returning: nil) }
                }
            }
            let box = TaskBox(task)
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                box.task.cancel()
                if once.claim() { c.resume(returning: nil) }
            }
        }
    }
}

private final class TaskBox: @unchecked Sendable {
    let task: SFSpeechRecognitionTask
    init(_ task: SFSpeechRecognitionTask) { self.task = task }
}


/// Answers about attached files without a language model: what each one is and what it holds.
enum AttachmentAnswer {
    static func describe(_ files: [ChatAttachment], question: String, korean: Bool) -> String {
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
