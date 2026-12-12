import Foundation

/// Korean two-set (두벌식) composition for Kyora's own on-screen keyboard: jamo typed one at a
/// time become syllables — ㅎ ㅏ ㄴ → 한, ㄱ ㅗ ㅏ → 과, ㄷ ㅏ ㄹ ㄱ → 닭, and a following vowel
/// takes the last consonant with it (닭 + ㅏ → 달 + 가). Platform-independent.
public struct HangulComposer: Equatable {
    /// The jamo of the syllable being composed, in typing order.
    public private(set) var sequence: [Character] = []

    public var isComposing: Bool { !sequence.isEmpty }

    /// The syllable (or lone jamo) being composed; "" when nothing is.
    public var display: String { Self.render(sequence) }

    public static func isConsonant(_ c: Character) -> Bool { Hangul.leads.contains(c) }
    public static func isVowel(_ c: Character) -> Bool { Hangul.vowels.contains(c) }
    public static func isJamo(_ c: Character) -> Bool { isConsonant(c) || isVowel(c) }

    /// Type one jamo. Returns text finished by it (possibly empty); `display` is then the new
    /// composing syllable.
    public mutating func type(_ jamo: Character) -> String {
        guard Self.isJamo(jamo) else { return commit() + String(jamo) }
        if sequence.isEmpty {
            sequence = [jamo]
            return ""
        }
        let p = Self.parts(sequence)
        if Self.isConsonant(jamo) {
            // A lead and its vowel(s) can take a final consonant, a final can grow into a pair.
            if p.lead != nil && !p.vowels.isEmpty {
                if p.tails.isEmpty && Self.canEnd(jamo) {
                    sequence.append(jamo)
                    return ""
                }
                if p.tails.count == 1 && Self.compoundTail(p.tails[0], jamo) != nil {
                    sequence.append(jamo)
                    return ""
                }
            }
            return restart(with: [jamo])
        }
        // A vowel.
        if p.lead != nil && p.vowels.isEmpty {
            sequence.append(jamo)
            return ""
        }
        if p.tails.isEmpty {
            if p.vowels.count == 1 && Self.compoundVowel(p.vowels[0], jamo) != nil {
                sequence.append(jamo)
                return ""
            }
            return restart(with: [jamo])
        }
        // The last consonant moves on and starts the next syllable with this vowel.
        let moved: Character = sequence.removeLast()
        return restart(with: [moved, jamo])
    }

    /// Backspace inside the composing syllable (one jamo); false when nothing was composed.
    public mutating func backspace() -> Bool {
        guard !sequence.isEmpty else { return false }
        sequence.removeLast()
        return true
    }

    /// Finish the composing syllable: returns it; nothing is composed afterwards.
    public mutating func commit() -> String {
        let finished: String = display
        sequence = []
        return finished
    }

    private mutating func restart(with jamo: [Character]) -> String {
        let finished: String = commit()
        sequence = jamo
        return finished
    }

    // MARK: Tables

    private struct Parts {
        public var lead: Character?
        public var vowels: [Character] = []
        public var tails: [Character] = []
    }

    private static func parts(_ sequence: [Character]) -> Parts {
        var p = Parts()
        var i = 0
        if i < sequence.count, isConsonant(sequence[i]) {
            p.lead = sequence[i]
            i += 1
        }
        while i < sequence.count, isVowel(sequence[i]) {
            p.vowels.append(sequence[i])
            i += 1
        }
        while i < sequence.count {
            p.tails.append(sequence[i])
            i += 1
        }
        return p
    }

    /// Can this consonant end a syllable (ㄸ ㅃ ㅉ cannot)?
    public static func canEnd(_ c: Character) -> Bool {
        Hangul.tails.contains(where: { $0 == c })
    }

    public static func compoundVowel(_ a: Character, _ b: Character) -> Character? {
        switch (a, b) {
        case ("ㅗ", "ㅏ"): return "ㅘ"
        case ("ㅗ", "ㅐ"): return "ㅙ"
        case ("ㅗ", "ㅣ"): return "ㅚ"
        case ("ㅜ", "ㅓ"): return "ㅝ"
        case ("ㅜ", "ㅔ"): return "ㅞ"
        case ("ㅜ", "ㅣ"): return "ㅟ"
        case ("ㅡ", "ㅣ"): return "ㅢ"
        default: return nil
        }
    }

    public static func compoundTail(_ a: Character, _ b: Character) -> Character? {
        switch (a, b) {
        case ("ㄱ", "ㅅ"): return "ㄳ"
        case ("ㄴ", "ㅈ"): return "ㄵ"
        case ("ㄴ", "ㅎ"): return "ㄶ"
        case ("ㄹ", "ㄱ"): return "ㄺ"
        case ("ㄹ", "ㅁ"): return "ㄻ"
        case ("ㄹ", "ㅂ"): return "ㄼ"
        case ("ㄹ", "ㅅ"): return "ㄽ"
        case ("ㄹ", "ㅌ"): return "ㄾ"
        case ("ㄹ", "ㅍ"): return "ㄿ"
        case ("ㄹ", "ㅎ"): return "ㅀ"
        case ("ㅂ", "ㅅ"): return "ㅄ"
        default: return nil
        }
    }

    private static func combined(_ jamo: [Character], _ pair: (Character, Character) -> Character?) -> Character? {
        if jamo.count == 1 { return jamo[0] }
        if jamo.count == 2 { return pair(jamo[0], jamo[1]) }
        return nil
    }

    /// The text a jamo sequence shows: a syllable, or a lone (compatibility) jamo.
    public static func render(_ sequence: [Character]) -> String {
        guard !sequence.isEmpty else { return "" }
        let p = parts(sequence)
        guard let lead = p.lead else {
            return combined(p.vowels, compoundVowel).map { String($0) } ?? String(sequence)
        }
        if p.vowels.isEmpty { return String(lead) }
        guard let leadIndex = Hangul.leads.firstIndex(of: lead),
              let vowel = combined(p.vowels, compoundVowel),
              let vowelIndex = Hangul.vowels.firstIndex(of: vowel) else { return String(sequence) }
        var tailIndex = 0
        if !p.tails.isEmpty {
            guard let tail = combined(p.tails, compoundTail),
                  let index = Hangul.tails.firstIndex(where: { $0 == tail }) else { return String(sequence) }
            tailIndex = index
        }
        let code: UInt32 = Hangul.syllableBase + UInt32((leadIndex * 21 + vowelIndex) * 28 + tailIndex)
        guard let scalar = Unicode.Scalar(code) else { return String(sequence) }
        return String(Character(scalar))
    }

    public init(sequence: [Character] = []) {
        self.sequence = sequence
    }
}

/// Applies Kyora's on-screen keyboard to a text: letters, jamo (composed into syllables),
/// space, backspace and pasted text. The syllable being composed is always the text's last
/// character; if the text changed in some other way meanwhile, composition starts afresh.
public struct KeyboardTextEditor {
    public private(set) var composer = HangulComposer()
    private var lastText: String?

    public mutating func type(_ key: Character, into text: inout String) {
        sync(text)
        if HangulComposer.isJamo(key) {
            if composer.isComposing && !text.isEmpty { text.removeLast() }
            let finished: String = composer.type(key)
            text += finished + composer.display
        } else {
            _ = composer.commit()
            text.append(key)
        }
        lastText = text
    }

    public mutating func insert(_ string: String, into text: inout String) {
        sync(text)
        _ = composer.commit()
        text += string
        lastText = text
    }

    public mutating func backspace(_ text: inout String) {
        sync(text)
        if composer.isComposing {
            if !text.isEmpty { text.removeLast() }
            _ = composer.backspace()
            text += composer.display
        } else if !text.isEmpty {
            text.removeLast()
        }
        lastText = text
    }

    /// The composing syllable is finished as it stands (before sending, switching layout…).
    public mutating func endComposition() {
        _ = composer.commit()
    }

    private mutating func sync(_ text: String) {
        if let lastText, lastText != text { composer = HangulComposer() }
        if lastText == nil { composer = HangulComposer() }
    }

    public init(composer: HangulComposer = HangulComposer(), lastText: String? = nil) {
        self.composer = composer
        self.lastText = lastText
    }
}

/// The on-screen keyboard's keys.
public enum KeyboardLayouts {
    public enum Layout: String { case korean, english, symbols }

    public static func rows(_ layout: Layout, shifted: Bool) -> [[Character]] {
        switch layout {
        case .korean:
            return shifted ? koreanShifted : korean
        case .english:
            return english.map { row in shifted ? row.map { Character($0.uppercased()) } : row }
        case .symbols:
            return shifted ? symbolsMore : symbols
        }
    }

    public static let korean: [[Character]] = [Array("ㅂㅈㄷㄱㅅㅛㅕㅑㅐㅔ"), Array("ㅁㄴㅇㄹㅎㅗㅓㅏㅣ"), Array("ㅋㅌㅊㅍㅠㅜㅡ")]
    public static let koreanShifted: [[Character]] = [Array("ㅃㅉㄸㄲㅆㅛㅕㅑㅒㅖ"), Array("ㅁㄴㅇㄹㅎㅗㅓㅏㅣ"), Array("ㅋㅌㅊㅍㅠㅜㅡ")]
    public static let english: [[Character]] = [Array("qwertyuiop"), Array("asdfghjkl"), Array("zxcvbnm")]
    public static let symbols: [[Character]] = [Array("1234567890"), Array("-/:;()&@\""), Array(".,?!'#%")]
    public static let symbolsMore: [[Character]] = [Array("[]{}^*+=_\\"), Array("|~<>$€£₩•"), Array(".,?!'`…")]

    /// The jamo keys to press for a Korean text (for tests): 한 → ㅎ ㅏ ㄴ, 과 → ㄱ ㅗ ㅏ.
    public static func jamoKeys(for text: String) -> [Character] {
        var keys: [Character] = []
        for ch in text {
            guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1, Hangul.isSyllable(scalar) else {
                keys.append(ch)
                continue
            }
            let index = Int(scalar.value - Hangul.syllableBase)
            let lead: Character = Hangul.leads[index / (21 * 28)]
            let vowel: Character = Hangul.vowels[(index % (21 * 28)) / 28]
            keys.append(lead)
            keys += splitVowel(vowel)
            if let tail = Hangul.tails[index % 28] { keys += splitTail(tail) }
        }
        return keys
    }

    private static func splitVowel(_ v: Character) -> [Character] {
        switch v {
        case "ㅘ": return ["ㅗ", "ㅏ"]
        case "ㅙ": return ["ㅗ", "ㅐ"]
        case "ㅚ": return ["ㅗ", "ㅣ"]
        case "ㅝ": return ["ㅜ", "ㅓ"]
        case "ㅞ": return ["ㅜ", "ㅔ"]
        case "ㅟ": return ["ㅜ", "ㅣ"]
        case "ㅢ": return ["ㅡ", "ㅣ"]
        default: return [v]
        }
    }

    private static func splitTail(_ t: Character) -> [Character] {
        switch t {
        case "ㄳ": return ["ㄱ", "ㅅ"]
        case "ㄵ": return ["ㄴ", "ㅈ"]
        case "ㄶ": return ["ㄴ", "ㅎ"]
        case "ㄺ": return ["ㄹ", "ㄱ"]
        case "ㄻ": return ["ㄹ", "ㅁ"]
        case "ㄼ": return ["ㄹ", "ㅂ"]
        case "ㄽ": return ["ㄹ", "ㅅ"]
        case "ㄾ": return ["ㄹ", "ㅌ"]
        case "ㄿ": return ["ㄹ", "ㅍ"]
        case "ㅀ": return ["ㄹ", "ㅎ"]
        case "ㅄ": return ["ㅂ", "ㅅ"]
        default: return [t]
        }
    }
}
