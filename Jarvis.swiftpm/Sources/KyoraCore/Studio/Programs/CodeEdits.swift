import Foundation

/// One change the coding agent makes to a workspace file.
public struct CodeEdit: Equatable, Codable, Sendable {
    public enum Action: String, Codable, Sendable { case create, replace, patch, delete }
    public var path: String
    public var action: Action
    /// For `patch`: the exact text to find (a few distinctive lines).
    public var search: String = ""
    /// For `patch`: what replaces it; for `create`/`replace`: the whole file.
    public var replacement: String = ""

    public init(path: String, action: Action, search: String = "", replacement: String = "") {
        self.path = path
        self.action = action
        self.search = search
        self.replacement = replacement
    }

    /// Parse the action word a language model produced ("Create", "edit", "modify", "remove"…).
    public static func action(from word: String) -> Action? {
        switch word.lowercased().trimmingCharacters(in: .whitespaces) {
        case "create", "add", "new", "write": return .create
        case "replace", "rewrite", "overwrite": return .replace
        case "patch", "edit", "modify", "change", "update", "fix": return .patch
        case "delete", "remove": return .delete
        default: return nil
        }
    }
}

/// Applies coding-agent edits to a sandboxed workspace, tolerating the small differences in
/// whitespace that language models make when they quote code.
public enum CodeEditApplier {
    public struct Result: Equatable {
        public var applied: [String] = []
        public var failed: [String] = []

        public init(applied: [String] = [], failed: [String] = []) {
            self.applied = applied
            self.failed = failed
        }
    }

    public static func apply(_ edits: [CodeEdit], to fs: SandboxFS) -> Result {
        var result = Result()
        for edit in edits {
            let path = SandboxFS.normalize(edit.path)
            do {
                switch edit.action {
                case .create, .replace:
                    try fs.writeText(path, edit.replacement)
                    result.applied.append("\(edit.action.rawValue) \(path)")
                case .delete:
                    try fs.remove(path)
                    result.applied.append("delete \(path)")
                case .patch:
                    guard fs.exists(path) else {
                        // Patching a file that does not exist yet: create it from the replacement.
                        try fs.writeText(path, edit.replacement)
                        result.applied.append("create \(path)")
                        continue
                    }
                    let text = try fs.readText(path)
                    if edit.search.isEmpty {
                        try fs.writeText(path, text + (text.hasSuffix("\n") || text.isEmpty ? "" : "\n") + edit.replacement)
                        result.applied.append("append \(path)")
                    } else if let patched = patch(text, search: edit.search, replacement: edit.replacement) {
                        try fs.writeText(path, patched)
                        result.applied.append("patch \(path)")
                    } else {
                        result.failed.append("patch \(path): the text to change was not found")
                    }
                }
            } catch {
                result.failed.append("\(edit.action.rawValue) \(path): \(error)")
            }
        }
        return result
    }

    /// Replace the first occurrence of `search` in `text`: exactly, else ignoring differences in
    /// whitespace (indentation, line endings, trailing spaces).
    public static func patch(_ text: String, search: String, replacement: String) -> String? {
        if let r = text.range(of: search) {
            return text.replacingCharacters(in: r, with: replacement)
        }
        let trimmedSearch = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSearch.isEmpty, let r = text.range(of: trimmedSearch) {
            return text.replacingCharacters(in: r, with: replacement.trimmingCharacters(in: .newlines))
        }
        // Whitespace-insensitive: compare the texts with every run of whitespace collapsed, then
        // map the match back to the original characters.
        let chars = Array(text)
        var squeezed: [Character] = []
        var origin: [Int] = []           // index in `chars` of each squeezed character
        var lastWasSpace = false
        for (i, ch) in chars.enumerated() {
            if ch.isWhitespace {
                if !lastWasSpace && !squeezed.isEmpty { squeezed.append(" "); origin.append(i) }
                lastWasSpace = true
            } else {
                squeezed.append(ch); origin.append(i)
                lastWasSpace = false
            }
        }
        let needle = Array(squeeze(trimmedSearch))
        guard !needle.isEmpty, needle.count <= squeezed.count else { return nil }
        var found: Int?
        var i = 0
        while i + needle.count <= squeezed.count {
            if squeezed[i] == needle[0] {
                let window: [Character] = Array(squeezed[i..<(i + needle.count)])
                if window == needle { found = i; break }
            }
            i += 1
        }
        guard let start = found else { return nil }
        let first = origin[start]
        let last = origin[start + needle.count - 1]
        let lower = text.index(text.startIndex, offsetBy: first)
        let upper = text.index(text.startIndex, offsetBy: last + 1)
        return text.replacingCharacters(in: lower..<upper, with: replacement.trimmingCharacters(in: .newlines))
    }

    public static func squeeze(_ s: String) -> String {
        s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}
