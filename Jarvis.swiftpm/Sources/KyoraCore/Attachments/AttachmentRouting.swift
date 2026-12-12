import Foundation

/// Files sent together with a message: whether the request is a question about them (answered in
/// the conversation, with their contents in context) or work on them for the studio
/// (convert, pack, patch, fix, modify, build…).
public enum AttachmentRouting {
    public enum Route: Equatable { case conversation, studio }

    public static let workWords = ["convert", "turn it into", "turn this into", "turn them into", "make it a", "make this a", "make an exe",
                            "into an exe", "pack", "package", "unpack", "unzip", "extract", "compress", "zip it", "patch", "apply the patch",
                            "fix", "debug", "repair", "modify", "edit the", "change the code", "refactor", "upgrade", "redesign",
                            "improve the", "add a feature", "add feature", "port it", "port this", "build", "compile", "rebuild",
                            "remake", "rewrite", "translate the code", "make the game", "make the app", "make the website",
                            "변환", "바꿔줘", "형식으로", "압축", "풀어", "패치", "고쳐", "수정", "디버그", "리팩토링", "업그레이드",
                            "다시 디자인", "재디자인", "리디자인", "개선", "기능 추가", "기능을 추가", "빌드", "컴파일", "이식", "다시 만들"]

    public static let questionWords = ["what", "why", "how", "who", "when", "where", "which", "summarize", "summarise", "summary",
                                "explain", "describe", "tell me", "read", "translate", "analyse", "analyze", "review", "check",
                                "is there", "are there", "does", "do you", "can you see", "look at",
                                "뭐", "무엇", "무슨", "왜", "어떻게", "누가", "언제", "어디", "요약", "설명", "알려", "읽어", "번역",
                                "분석", "검토", "확인", "보여", "있어?", "있나"]

    /// Target formats named in a request ("to json", "as an exe", "json으로").
    public static let formats = ["json", "yaml", "yml", "csv", "tsv", "xml", "ini", "toml", "plist", "markdown", "md", "html", "txt", "text",
                          "exe", "app", "zip", "tar", "gzip", "sh", "pdf", "svg", "obj", "stl"]

    public static func route(text: String, kinds: [FileKind.Category]) -> Route {
        let lower = " " + text.lowercased() + " "
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            // Only files: archives, programs and ROMs open in the studio; anything else is described.
            let workKinds: Set<FileKind.Category> = [.archive, .executable, .rom]
            return !kinds.isEmpty && kinds.allSatisfy { workKinds.contains($0) } ? .studio : .conversation
        }
        if workWords.contains(where: { lower.contains($0) }) { return .studio }
        if namesTargetFormat(lower) { return .studio }
        return .conversation
    }

    /// "to json", "into yaml", "as an exe", "json으로", "exe 파일로".
    public static func namesTargetFormat(_ lower: String) -> Bool {
        for f in formats {
            for pattern in [" to \(f)", " into \(f)", " as \(f)", " as a \(f)", " as an \(f)", " to a \(f)", " to an \(f)",
                            " into a \(f)", " into an \(f)", "\(f)로", "\(f)으로", "\(f) 파일로", "\(f) 형식"] where lower.contains(pattern) {
                return true
            }
        }
        return false
    }

    /// The format a request converts to ("convert this to json" → "json", "json으로 바꿔줘" → "json").
    public static func targetFormat(in text: String) -> String? {
        let lower = " " + text.lowercased() + " "
        var best: (String, String.Index)?
        for f in formats {
            for pattern in [" to \(f)", " into \(f)", " as \(f)", " as a \(f)", " as an \(f)", " to a \(f)", " to an \(f)",
                            " into a \(f)", " into an \(f)", " \(f)로", " \(f)으로", " \(f) 파일로", " \(f) 형식", ".\(f)로", ".\(f)으로"] {
                guard let r = lower.range(of: pattern) else { continue }
                // The word must end there ("to json", not "to jsonl").
                let after = lower[r.upperBound...].first
                if let a = after, a.isLetter && pattern.hasSuffix(f) { continue }
                if best == nil || r.lowerBound > best!.1 { best = (f, r.lowerBound) }
            }
        }
        guard let found = best?.0 else { return nil }
        switch found {
        case "yml": return "yaml"
        case "markdown": return "md"
        case "text": return "txt"
        default: return found
        }
    }

    /// What to ask when files arrive without words.
    public static func defaultRequest(korean: Bool, count: Int) -> String {
        if korean { return count == 1 ? "첨부한 파일의 내용을 알려줘." : "첨부한 파일들의 내용을 알려줘." }
        return count == 1 ? "Tell me what's in the attached file." : "Tell me what's in the attached files."
    }
}
