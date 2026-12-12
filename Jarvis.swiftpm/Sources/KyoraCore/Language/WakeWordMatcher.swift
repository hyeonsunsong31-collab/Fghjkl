import Foundation

/// Detects the wake phrase **"wake up Kyora"** in streaming speech transcripts,
/// tolerating recogniser errors ("wake up kiora", "wakeup kyra", "wake up kia ora") and
/// Korean renderings ("웨이크 업 쿄라", "쿄라 일어나").
public struct WakeWordMatcher {
    public struct Match: Equatable {
        /// Text spoken after the wake phrase (a command to run immediately), if any.
        public var trailingCommand: String
        public var confidence: Double
        public var language: DetectedLanguage

        public init(trailingCommand: String, confidence: Double, language: DetectedLanguage) {
            self.trailingCommand = trailingCommand
            self.confidence = confidence
            self.language = language
        }
    }

    public static let canonical = "wake up kyora"
    public static let response = "Kyora at your service, sir."

    private static let wakeVariants: Set<String> = ["wake", "wakes", "woke", "weak", "wait", "make", "wade", "way"]
    private static let upVariants: Set<String> = ["up", "app", "op", "a", "of", "upp"]
    private static let koreanPhrases = ["웨이크업쿄라", "웨이크업교라", "웨이크업키오라", "쿄라일어나", "쿄라깨어나", "쿄라기상", "쿄라일어나세요", "쿄라깨어나라",
                                        "일어나쿄라", "깨어나쿄라"]
    /// "Kyora" as the Korean recogniser writes it (also with a vocative: "쿄라야"). Never "켜라"
    /// ("turn it on"), which is one letter away.
    public static let koreanNames = ["쿄라", "교라", "꾜라", "키오라", "큐라"]
    /// The Korean recogniser often keeps English words in Latin letters ("Wake up 쿄라").
    private static let latinToHangul: [(String, String)] = [("wake up", "웨이크업"), ("wake-up", "웨이크업"), ("wakeup", "웨이크업"),
                                                            ("kyora", "쿄라"), ("kiora", "쿄라")]
    /// Spellings an English recogniser produces for "Kyora".
    private static let spellings: Set<String> = ["kyora", "kiora", "kyorah", "kiorah", "keora", "keyora", "kyoura", "kiyora", "kayora",
                                                 "kaiora", "kyorra", "chiora", "kyara", "kiara", "kiaora"]

    /// Is `word` a plausible recognition of "Kyora"?
    public static func isAssistantName(_ word: String) -> Bool {
        let w = word.lowercased().filter { $0.isLetter }
        if w.isEmpty { return false }
        if koreanNames.contains(where: { w.hasPrefix($0) }) { return true }
        if spellings.contains(w) { return true }
        // "Kyora's" / "Kyoras".
        if w.count > 4, w.hasSuffix("s"), spellings.contains(String(w.dropLast())) { return true }
        guard w.count >= 4, w.count <= 7, w.hasPrefix("k") else { return false }
        let d = FuzzyMatch.distance(w, "kyora")
        if d <= 1 { return true }
        // Two letters off only for the close-sounding starts ending in "a" ("kiara", "keira"),
        // never "korea" or "kyoto".
        return d == 2 && w.hasSuffix("a") && ["ky", "ki", "ke", "ka"].contains(where: { w.hasPrefix($0) })
    }

    /// How many tokens from `i` spell the name: 1, 2 ("kia ora", "key ora") or 0.
    public static func nameLength(_ tokens: [String], at i: Int) -> Int {
        guard i < tokens.count else { return 0 }
        if isAssistantName(tokens[i]) { return 1 }
        if i + 1 < tokens.count, tokens[i].count <= 3, !tokens[i].isEmpty, spellings.contains(tokens[i] + tokens[i + 1]) { return 2 }
        return 0
    }

    public func match(_ transcript: String) -> Match? {
        if let m = matchEnglish(transcript) { return m }
        return matchKorean(transcript)
    }

    private func matchEnglish(_ transcript: String) -> Match? {
        let original = transcript.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let tokens = original.map { $0.lowercased().filter { $0.isLetter || $0.isNumber } }
        guard !tokens.isEmpty else { return nil }

        for i in tokens.indices {
            // "wake up kyora" (3 tokens) or "wakeup kyora" (2 tokens), or "Kyora, wake up".
            var nameEnd: Int?
            var confidence = 0.0
            if i + 2 < tokens.count, Self.wakeVariants.contains(tokens[i]), Self.upVariants.contains(tokens[i + 1]) {
                let n: Int = Self.nameLength(tokens, at: i + 2)
                if n > 0 {
                    nameEnd = i + 1 + n
                    confidence = tokens[i] == "wake" && tokens[i + 1] == "up" && tokens[i + 2] == "kyora" ? 1 : 0.8
                }
            }
            if nameEnd == nil, i + 1 < tokens.count, ["wakeup", "wakup", "wakeapp"].contains(tokens[i]) {
                let n: Int = Self.nameLength(tokens, at: i + 1)
                if n > 0 { nameEnd = i + n; confidence = 0.85 }
            }
            if nameEnd == nil {
                let n: Int = Self.nameLength(tokens, at: i)
                if n > 0, i + n + 1 < tokens.count, Self.wakeVariants.contains(tokens[i + n]), Self.upVariants.contains(tokens[i + n + 1]) {
                    nameEnd = i + n + 1
                    confidence = 0.75
                }
            }
            guard let j = nameEnd else { continue }
            let rest = original[(j + 1)...].joined(separator: " ")
                .trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespaces))
            return Match(trailingCommand: rest, confidence: confidence, language: .english)
        }
        return nil
    }

    private func matchKorean(_ transcript: String) -> Match? {
        var unified = transcript
        for (latin, hangul) in Self.latinToHangul {
            unified = unified.replacingOccurrences(of: latin, with: hangul, options: .caseInsensitive)
        }
        let compact = unified.replacingOccurrences(of: " ", with: "")
            .filter { !$0.isPunctuation }
        guard Hangul.hangulRatio(compact) > 0 else { return nil }
        let jamoCompact = Array(Hangul.decompose(compact))
        var best: (phrase: String, end: Int, score: Double)?
        for phrase in Self.koreanPhrases {
            let p = Array(Hangul.decompose(phrase))
            guard jamoCompact.count >= p.count - 2 else { continue }
            // Slide a window of the phrase length (±1) over the transcript.
            for len in max(1, p.count - 1)...(p.count + 1) where len <= jamoCompact.count {
                for start in 0...(jamoCompact.count - len) {
                    let window = Array(jamoCompact[start..<(start + len)])
                    let d = FuzzyMatch.distance(window, p)
                    let score = 1 - Double(d) / Double(p.count)
                    if score >= 0.8, score > (best?.score ?? 0) {
                        best = (phrase, start + len, score)
                    }
                }
            }
        }
        guard let b = best else { return nil }
        // Map the jamo end index back to a character offset in the compact string.
        var jamoCount = 0
        var charEnd = compact.endIndex
        for idx in compact.indices {
            jamoCount += Hangul.decompose(String(compact[idx])).count
            if jamoCount >= b.end { charEnd = compact.index(after: idx); break }
        }
        var rest = String(compact[charEnd...])
        // Drop vocative/sentence endings left over ("요", "라").
        for suffix in ["요", "라", "세요"] where rest.hasPrefix(suffix) { rest.removeFirst(suffix.count) }
        return Match(trailingCommand: rest, confidence: b.score, language: .korean)
    }

    public init() {}
}
