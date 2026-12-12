import Foundation

/// What a video request asks for, read from English or Korean: the look (2D, pixel art,
/// HD-2D, 3D, realistic), length and shape of the picture, who is in it and what they do,
/// where and when it happens, the mood, camera work, titles, narration and music.
/// Fields the request leaves open stay empty and are chosen later by `VideoPlanner`.
public struct VideoBrief: Codable, Equatable {
    public enum Style: String, Codable, CaseIterable {
        case flat2D, pixel2D, hd2D, toon3D, realistic

        public var englishName: String {
            switch self {
            case .flat2D: return "2D cartoon"
            case .pixel2D: return "2D pixel art"
            case .hd2D: return "HD-2D"
            case .toon3D: return "3D animation"
            case .realistic: return "realistic"
            }
        }

        public var koreanName: String {
            switch self {
            case .flat2D: return "2D 카툰"
            case .pixel2D: return "2D 픽셀 아트"
            case .hd2D: return "HD-2D"
            case .toon3D: return "3D 애니메이션"
            case .realistic: return "실사풍"
            }
        }
    }

    public enum Aspect: String, Codable, CaseIterable { case landscape, portrait, square }

    /// Where pictures come from: drawn and rendered here, real photos and footage from free
    /// public archives, or images made by an on-device image model.
    public enum Source: String, Codable, CaseIterable { case procedural, internet, generated }

    public struct Actor: Codable, Equatable {
        public var kind: String
        public var count: Int = 1
        public var color: String?
        /// The one acted upon (chased, orbited, fought): "a cat chasing a *ball*".
        public var target: Bool = false
        public var size: Double = 1

        public init(kind: String, count: Int = 1, color: String? = nil, target: Bool = false, size: Double = 1) {
            self.kind = kind
            self.count = count
            self.color = color
            self.target = target
            self.size = size
        }
    }

    public var request: String = ""
    public var korean: Bool = false
    public var style: Style = .toon3D
    public var seconds: Double = 8
    public var aspect: Aspect = .landscape
    /// Picture height for landscape (the short side otherwise): 480, 720, 1080 or 2160.
    public var height: Int = 720
    public var fps: Int = 30
    public var actors: [Actor] = []
    /// Actions in the order mentioned; the first relational one (chase, race, fight, orbit) leads.
    public var actions: [String] = []
    public var setting: String = ""
    public var timeOfDay: String = ""
    public var weather: String = ""
    public var mood: String = ""
    public var camera: String = ""
    public var title: String?
    /// Text the request wants on screen ("with the words 'Happy birthday'").
    public var caption: String?
    public var narration: Bool = false
    /// Words the request wants spoken.
    public var narrationText: String?
    public var captions: Bool = false
    public var music: Bool = true
    public var genre: String?
    public var soundEffects: Bool = true
    /// Playback speed of the action: below 1 is slow motion, above 1 is fast.
    public var speed: Double = 1
    public var story: Bool = false
    public var source: Source = .procedural
    /// Search words for real photos and footage (English).
    public var topic: String = ""
    public var seed: UInt64 = 0
    /// Fields the request stated (the rest are defaults). Edits replace only these.
    public var stated: Set<String> = []

    /// The main action (relational actions first: who chases whom decides the whole shot).
    public var action: String {
        for a in actions where Self.relational.contains(a) { return a }
        return actions.first ?? ""
    }

    public static let relational: Set<String> = ["chase", "race", "fight", "orbit"]

    /// The picture size in pixels (even numbers, as video encoders require).
    public var pixelSize: (width: Int, height: Int) {
        let short: Int = height
        let long: Int = Int((Double(short) * 16 / 9).rounded())
        let evenLong: Int = long - long % 2
        switch aspect {
        case .landscape: return (evenLong, short)
        case .portrait: return (short, evenLong)
        case .square: return (short, short)
        }
    }

    public var lead: Actor? { actors.first { !$0.target } ?? actors.first }
    public var targetActor: Actor? { actors.first { $0.target } }

    // MARK: Parsing

    public static func parse(_ text: String) -> VideoBrief {
        var b = VideoBrief()
        let trimmed: String = text.trimmingCharacters(in: .whitespacesAndNewlines)
        b.request = trimmed
        b.seed = VideoRandom.seed(trimmed.lowercased())
        let lex = Lexed(Self.spacedScripts(trimmed))
        b.korean = lex.korean
        let lower: String = trimmed.lowercased()

        // One pass over every vocabulary so the longest phrase wins across categories
        // ("race car" is a car, not a race; "sky blue" a colour, not the sky).
        let found: [Match] = lex.matches(Self.combined)
        var styles: Set<String> = []
        var actorMatches: [(kind: String, span: Span)] = []
        var actionMatches: [(key: String, span: Span)] = []
        var colorMatches: [(key: String, span: Span)] = []
        var sizeMatches: [(factor: Double, span: Span)] = []
        for m in found {
            let parts = m.key.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            let kind: String = parts[0]
            let key: String = parts[1]
            switch kind {
            case "style": styles.insert(key)
            case "actor": actorMatches.append((key, m.span))
            case "action": actionMatches.append((key, m.span))
            case "setting": if b.setting.isEmpty { b.setting = key; b.stated.insert("setting") }
            case "time": if b.timeOfDay.isEmpty { b.timeOfDay = key; b.stated.insert("timeOfDay") }
            case "weather": if b.weather.isEmpty { b.weather = key; b.stated.insert("weather") }
            case "mood": if b.mood.isEmpty { b.mood = key; b.stated.insert("mood") }
            case "camera": if b.camera.isEmpty { b.camera = key; b.stated.insert("camera") }
            case "genre": if b.genre == nil { b.genre = key; b.stated.insert("genre") }
            case "color": colorMatches.append((key, m.span))
            case "size": sizeMatches.append((Double(key) ?? 1, m.span))
            default: break
            }
        }

        // Style.
        if let s = Self.style(from: styles) {
            b.style = s
            b.stated.insert("style")
        }

        // Actions in order of mention.
        for a in actionMatches where !b.actions.contains(a.key) { b.actions.append(a.key) }
        if !b.actions.isEmpty { b.stated.insert("actions") }

        // Characters with their counts, colours, sizes and roles.
        let actionSpan: Span? = actionMatches.first { Self.relational.contains($0.key) }?.span ?? actionMatches.first?.span
        let passive: Bool = lex.tokens.contains("by") && (lex.tokens.contains("chased") || lex.tokens.contains("followed") || lex.tokens.contains("orbited"))
        for (kind, span) in actorMatches {
            // "3개가", "세 개를": 개 after a number counts things; it is not a dog.
            if kind == "dog" && span.start >= 1 && lex.tokens[span.start].hasPrefix("개") && Self.isNumberWord(lex.tokens[span.start - 1]) { continue }
            // "at the castle", "inside the house": a place after a preposition is where it happens.
            if let place = Self.placeSettings[kind], actorMatches.count >= 2, b.setting.isEmpty || b.setting == place,
               Self.followsPlaceWord(span, lex: lex) {
                if b.setting.isEmpty { b.setting = place; b.stated.insert("setting") }
                continue
            }
            var actor = Actor(kind: kind)
            actor.count = Self.count(near: span, lex: lex) ?? (kind == "people" ? 3 : 1)
            actor.color = Self.adjective(colorMatches, before: span, lex: lex)
            if let size = sizeMatches.first(where: { $0.span.end == span.start || $0.span.end + 1 == span.start }) { actor.size = size.factor }
            if let a = actionSpan, Self.relational.contains(b.action) {
                if lex.korean {
                    let token: String = lex.tokens[span.end - 1]
                    actor.target = VideoVocabulary.koreanObjectEndings.contains { token.hasSuffix($0) }
                } else {
                    actor.target = passive ? span.start < a.start : span.start > a.start
                }
            }
            b.actors.append(actor)
        }
        // A relational action needs one of each role.
        if b.actors.count >= 2 && !b.actors.contains(where: { $0.target }) && Self.relational.contains(b.action) {
            b.actors[b.actors.count - 1].target = true
        }
        if b.actors.count >= 2 && b.actors.allSatisfy({ $0.target }) { b.actors[0].target = false }
        if !b.actors.isEmpty { b.stated.insert("actors") }

        // Length.
        if let d = NumberParsing.duration(in: trimmed), d > 0 {
            b.seconds = d.clamped(2, Self.maxSeconds)
            b.stated.insert("seconds")
        } else if lex.has(["short video", "short clip", "quick video", "quick clip", "short animation", "짧은 영상", "짧은 동영상", "짧은 클립", "짧게"]) {
            b.seconds = 6
            b.stated.insert("seconds")
        } else if lex.has(["long video", "longer video", "long animation", "긴 영상", "긴 동영상", "길게"]) {
            b.seconds = 20
            b.stated.insert("seconds")
        }

        // Picture shape, size and frame rate.
        if lex.has(VideoVocabulary.portraitWords) || lower.contains("9:16") || lower.contains("9x16") {
            b.aspect = .portrait
            b.stated.insert("aspect")
        } else if lex.has(VideoVocabulary.squareWords) || lower.contains("1:1") {
            b.aspect = .square
            b.stated.insert("aspect")
        } else if lex.has(VideoVocabulary.landscapeWords) || lower.contains("16:9") {
            b.aspect = .landscape
            b.stated.insert("aspect")
        }
        let styleFree: Lexed = Self.withoutStyleWords(lex)
        if styleFree.has(VideoVocabulary.uhdWords) {
            b.height = 2160
            b.stated.insert("height")
        } else if styleFree.has(VideoVocabulary.fullHDWords) {
            b.height = 1080
            b.stated.insert("height")
        } else if styleFree.has(VideoVocabulary.lowWords) {
            b.height = 480
            b.stated.insert("height")
        } else if styleFree.has(["720 p", "720", "hd"]) {
            b.height = 720
            b.stated.insert("height")
        }
        if lex.has(VideoVocabulary.smoothFPSWords) {
            b.fps = 60
            b.stated.insert("fps")
        } else if lex.has(VideoVocabulary.cinematicFPSWords) {
            b.fps = 24
            b.stated.insert("fps")
        } else if lex.has(["30 fps", "30 프레임"]) {
            b.fps = 30
            b.stated.insert("fps")
        }

        // Words in quotes: a title, on-screen text or lines to speak.
        Self.readQuotes(trimmed, into: &b)
        if b.title == nil, let t = Self.unquotedTitle(trimmed) {
            b.title = t
            b.stated.insert("title")
        }

        // Sound, narration, pace and story.
        if lex.has(VideoVocabulary.narrationWords) {
            b.narration = true
            b.stated.insert("narration")
        }
        if lex.has(VideoVocabulary.captionWords) {
            b.captions = true
            b.stated.insert("captions")
        }
        if lex.has(VideoVocabulary.noMusicWords) {
            b.music = false
            b.stated.insert("music")
        } else if b.genre != nil || lex.has(["with music", "background music", "soundtrack", "bgm", "음악과", "음악을 넣", "배경음악", "브금"]) {
            b.music = true
            b.stated.insert("music")
        }
        if lex.has(VideoVocabulary.noEffectsWords) {
            b.soundEffects = false
            b.stated.insert("soundEffects")
        }
        if lex.has(VideoVocabulary.slowWords) {
            b.speed = lex.has(["slow motion", "slowmo", "slow mo", "슬로우 모션", "슬로모션"]) ? 0.4 : 0.65
            b.stated.insert("speed")
        } else if lex.has(VideoVocabulary.fastWords) {
            b.speed = lex.has(["time lapse", "timelapse", "타임랩스"]) ? 3 : 1.6
            b.stated.insert("speed")
        }
        if lex.has(VideoVocabulary.storyWords) {
            b.story = true
            b.stated.insert("story")
        }
        if lex.has(VideoVocabulary.internetWords) {
            b.source = .internet
            b.stated.insert("source")
            if !b.stated.contains("style") { b.style = .realistic }
        } else if lex.has(VideoVocabulary.generatedWords) {
            b.source = .generated
            b.stated.insert("source")
        }

        b.topic = Self.topic(trimmed, brief: b)
        if !b.stated.contains("style") { b.style = Self.defaultStyle(for: b) }
        return b
    }

    public static let maxSeconds: Double = 180

    /// Props that also name a place, and the setting they become after "at", "in", "over"...
    public static let placeSettings: [String: String] = ["castle": "castle", "house": "room"]
    public static let placePrepositions: Set<String> = ["at", "in", "inside", "near", "outside", "over", "above", "around", "within", "into", "to",
                                                 "toward", "towards", "behind", "beside", "through", "across", "past", "from"]
    public static let placeFillers: Set<String> = ["the", "a", "an", "old", "big", "huge", "giant", "great", "ancient", "royal", "tall", "dark",
                                            "haunted", "magic", "magical", "enchanted", "his", "her", "their", "my", "its", "our", "your",
                                            "little", "small", "tiny", "stone", "medieval", "fairy", "tale", "fairytale", "beautiful"]

    /// Whether a preposition of place comes just before `span` (a few describing words may sit between).
    public static func followsPlaceWord(_ span: Span, lex: Lexed) -> Bool {
        var i: Int = span.start - 1
        var skipped: Int = 0
        while i >= 0 && skipped <= 3 {
            let token: String = lex.tokens[i]
            if placePrepositions.contains(token) { return true }
            if !placeFillers.contains(token) && !DesignVocabulary.colors.contains(where: { $0.words.contains(token) }) { return false }
            i -= 1
            skipped += 1
        }
        return false
    }

    /// Every vocabulary in one list, keys prefixed with their category.
    public static let combined: [(key: String, words: [String])] = {
        var all: [(key: String, words: [String])] = []
        func add(_ prefix: String, _ entries: [(key: String, words: [String])]) {
            for e in entries { all.append((prefix + ":" + e.key, e.words)) }
        }
        add("style", VideoVocabulary.styles)
        add("actor", VideoVocabulary.actors)
        add("action", VideoVocabulary.actions)
        add("setting", VideoVocabulary.settings)
        add("time", VideoVocabulary.times)
        add("weather", VideoVocabulary.weathers)
        add("mood", VideoVocabulary.moods)
        add("camera", VideoVocabulary.cameras)
        add("genre", VideoVocabulary.genres)
        add("color", DesignVocabulary.colors)
        for s in DesignVocabulary.sizes { all.append(("size:" + String(Double(s.factor)), s.words)) }
        return all
    }()

    /// The look asked for when several style words appear ("3D pixel art" is HD-2D).
    public static func style(from keys: Set<String>) -> Style? {
        if keys.contains("hd2D") { return .hd2D }
        if keys.contains("pixel2D") { return keys.contains("toon3D") ? .hd2D : .pixel2D }
        if keys.contains("realistic") { return .realistic }
        if keys.contains("toon3D") { return .toon3D }
        if keys.contains("flat2D") { return .flat2D }
        return nil
    }

    /// The look that suits the content when the request names none: real places and
    /// vehicles look best realistic, fantasy adventurers in HD-2D, fairy tales drawn flat,
    /// and characters as 3D animation.
    public static func defaultStyle(for b: VideoBrief) -> Style {
        if b.source == .internet { return .realistic }
        let kinds: [String] = b.actors.map(\.kind)
        let rpg: Set<String> = ["knight", "wizard", "princess", "slime", "monster", "ninja"]
        if kinds.contains(where: { rpg.contains($0) }) || b.setting == "dungeon" || b.setting == "castle" { return .hd2D }
        if b.story && b.actors.contains(where: { VideoVocabulary.animals.contains($0.kind) || VideoVocabulary.humans.contains($0.kind) }) {
            return .flat2D
        }
        let living: Bool = kinds.contains { VideoVocabulary.animals.contains($0) || VideoVocabulary.humans.contains($0) || $0 == "robot" || $0 == "slime" || $0 == "ghost" }
        if !living {
            let realPlaces: Set<String> = ["space", "moon", "mars", "mountains", "ocean", "desert", "volcano", "city", "snow", "beach", "lake", "forest",
                                           "underwater", "sky", "road"]
            if realPlaces.contains(b.setting) || kinds.contains(where: { VideoVocabulary.vehicles.contains($0) || $0 == "planet" }) {
                return .realistic
            }
        }
        return .toon3D
    }

    /// How many: "three cats", "3 cats", "고양이 세 마리", "두 대의 자동차".
    public static func count(near span: Span, lex: Lexed) -> Int? {
        let tokens: [String] = lex.tokens
        // Before the noun, past adjectives: "three cats", "3 big red cars", "a pair of".
        var k: Int = span.start - 1
        var skipped = 0
        while k >= 0 && skipped <= 2 {
            let word: String = tokens[k]
            if let n = Int(word), n > 0 { return Swift.min(n, 12) }
            if let n = DesignVocabulary.englishNumbers[word] { return Swift.min(n, 12) }
            if word == "of" && k >= 1, let n = DesignVocabulary.englishNumbers[tokens[k - 1]] { return Swift.min(n, 12) }
            let adjective: Bool = DesignVocabulary.colors.contains { $0.words.contains(word) } || DesignVocabulary.sizes.contains { $0.words.contains(word) }
                || ["cute", "little", "tiny", "fluffy", "happy", "brave", "shiny", "old", "young", "baby"].contains(word)
            guard adjective else { break }
            k -= 1
            skipped += 1
        }
        guard lex.korean else { return nil }
        let counters: [String] = ["마리", "대", "명", "척", "개", "그루", "송이", "채", "대의", "마리의", "명의"]
        // After the noun: "고양이 세 마리", "고양이 3마리"; before it: "세 마리의 고양이".
        let windows: [Int] = [span.end, span.end + 1, span.start - 2, span.start - 3]
        for i in windows where i >= 0 && i + 1 < tokens.count {
            let number: String = tokens[i]
            let counter: String = tokens[i + 1]
            guard counters.contains(where: { counter.hasPrefix($0) }) else { continue }
            if let n = Int(number), n > 0 { return Swift.min(n, 12) }
            for (word, value) in DesignVocabulary.koreanNumbers where number == word { return Swift.min(value, 12) }
        }
        return nil
    }

    /// A colour word right before the noun ("red cat", "빨간 고양이") or, in English, right after
    /// it with a linking word ("a cat that is orange" is rare; the adjective form covers most requests).
    public static func adjective(_ colors: [(key: String, span: Span)], before span: Span, lex: Lexed) -> String? {
        for c in colors {
            if c.span.end == span.start { return c.key }
            // One word between: "big red cat", "아주 빨간 고양이", "a red little cat".
            if c.span.end + 1 == span.start { return c.key }
        }
        return nil
    }

    /// A space between Latin letters and Hangul ("3D로" → "3D 로", "HD-2D로"), so English
    /// words followed by Korean particles still match.
    public static func spacedScripts(_ text: String) -> String {
        var out = ""
        var previous: Character = " "
        for ch in text {
            let hangul: Bool = DesignVocabulary.containsHangul(String(ch))
            let previousHangul: Bool = DesignVocabulary.containsHangul(String(previous))
            let latin: Bool = ch.isASCII && (ch.isLetter || ch.isNumber)
            let previousLatin: Bool = previous.isASCII && (previous.isLetter || previous.isNumber)
            if (hangul && previousLatin && previous.isLetter) || (latin && ch.isLetter && previousHangul) { out.append(" ") }
            out.append(ch)
            previous = ch
        }
        return out
    }

    public static func isNumberWord(_ token: String) -> Bool {
        if Int(token) != nil { return true }
        return DesignVocabulary.koreanNumbers.contains { $0.0 == token } || DesignVocabulary.englishNumbers[token] != nil
    }

    /// The tokens with style words removed ("HD-2D" must not read as an HD resolution).
    public static func withoutStyleWords(_ lex: Lexed) -> Lexed {
        let spans: [Span] = lex.spans(of: VideoVocabulary.styles.flatMap(\.words))
        guard !spans.isEmpty else { return lex }
        var kept: [String] = []
        for (i, t) in lex.tokens.enumerated() where !spans.contains(where: { $0.start <= i && i < $0.end }) { kept.append(t) }
        return Lexed(kept.joined(separator: " "))
    }

    // MARK: Titles, captions and spoken lines

    private static let quotePairs: [(open: Character, close: Character)] = [("\"", "\""), ("“", "”"), ("'", "'"), ("‘", "’"), ("「", "」"), ("『", "』")]

    /// Quoted text, classified by the words before it: a title, words on screen, or words to speak.
    public static func readQuotes(_ text: String, into b: inout VideoBrief) {
        let chars: [Character] = Array(text)
        var i = 0
        while i < chars.count {
            let c: Character = chars[i]
            guard let pair = quotePairs.first(where: { $0.open == c }) else { i += 1; continue }
            // An apostrophe inside a word ("cat's") is not a quote.
            if c == "'" && i > 0 && chars[i - 1].isLetter { i += 1; continue }
            var j = i + 1
            while j < chars.count && chars[j] != pair.close { j += 1 }
            guard j < chars.count, j > i + 1 else { i += 1; continue }
            let quoted: String = String(chars[(i + 1)..<j]).trimmingCharacters(in: .whitespaces)
            let before: String = String(chars[Swift.max(0, i - 28)..<i]).lowercased()
            let after: String = String(chars[(j + 1)..<Swift.min(chars.count, j + 14)])
            let narrationCue: Bool = ["narrat", "voice", "say", "says", "saying", "speak", "내레이션", "나레이션", "말하", "말해", "대사", "외치"].contains { before.contains($0) || after.contains($0) }
            let captionCue: Bool = ["caption", "text", "words", "subtitle", "written", "자막", "문구", "글자", "글씨", "적힌", "쓰인"].contains { before.contains($0) || after.contains($0) }
            let titleCue: Bool = ["title", "titled", "called", "named", "제목"].contains { before.contains($0) || after.contains($0) }
            if titleCue && b.title == nil {
                b.title = quoted
                b.stated.insert("title")
            } else if narrationCue && b.narrationText == nil {
                b.narrationText = quoted
                b.narration = true
                b.stated.insert("narration")
            } else if captionCue && b.caption == nil {
                b.caption = quoted
                b.stated.insert("caption")
            } else if b.title == nil {
                b.title = quoted
                b.stated.insert("title")
            }
            i = j + 1
        }
    }

    /// "titled The Long Way Home", "called Moon Cat", "제목은 별빛 여행으로".
    public static func unquotedTitle(_ text: String) -> String? {
        let patterns: [String] = [
            #"(?i)\b(?:titled|entitled|with the title|called)\s+([A-Za-z0-9][^,.!?]{1,40})"#,
            #"제목(?:은|는|을|:)\s*([^,.!?]{1,30}?)\s*(?:으로|로|이라고|라고|$)"#,
        ]
        for p in patterns {
            guard let r = text.range(of: p, options: .regularExpression) else { continue }
            let whole: String = String(text[r])
            guard let inner = try? NSRegularExpression(pattern: p).firstMatch(in: whole, range: NSRange(whole.startIndex..., in: whole)),
                  inner.numberOfRanges > 1, let g = Range(inner.range(at: 1), in: whole) else { continue }
            var title: String = String(whole[g]).trimmingCharacters(in: .whitespaces)
            // Stop at the next instruction: "called Moon Cat with music".
            for stop in [" with ", " and ", " in ", " at ", " for ", " that "] {
                if let s = title.range(of: stop) { title = String(title[..<s.lowerBound]) }
            }
            if title.count >= 2 { return title }
        }
        return nil
    }

    /// English search words for real photos and footage.
    public static func topic(_ text: String, brief b: VideoBrief) -> String {
        // "a documentary about the Apollo moon landing" → the words after "about".
        if let r = text.range(of: #"(?i)\b(?:about|on the topic of|showing)\s+([A-Za-z0-9][^,.!?]{2,60})"#, options: .regularExpression) {
            var phrase: String = String(text[r])
            for lead in ["about ", "About ", "on the topic of ", "showing ", "Showing "] where phrase.hasPrefix(lead) {
                phrase = String(phrase.dropFirst(lead.count))
            }
            for stop in [" with ", " in the style", " for ", " that ", " as "] {
                if let s = phrase.range(of: stop) { phrase = String(phrase[..<s.lowerBound]) }
            }
            if phrase.count >= 3 { return phrase.trimmingCharacters(in: .whitespaces) }
        }
        var words: [String] = []
        for a in b.actors { if let n = VideoVocabulary.englishNames[a.kind] { words.append(n) } }
        if let a = b.actions.first, a != "play" { words.append(a) }
        if !b.setting.isEmpty, let n = VideoVocabulary.englishNames[b.setting] {
            words.append(n.replacingOccurrences(of: "the ", with: ""))
        }
        if b.timeOfDay == "night" || b.timeOfDay == "sunset" { words.append(b.timeOfDay) }
        return words.joined(separator: " ")
    }

    // MARK: Edits ("make it longer", "now at night", "3D로 바꿔줘")

    /// Is this text a change to the last video rather than a new one?
    public static func isEdit(_ text: String) -> Bool {
        let lex = Lexed(text)
        let cues: [String] = ["make it", "make this", "change it", "change the", "instead", "now make", "turn it into", "redo", "again", "but",
                              "longer", "shorter", "slower", "faster", "add", "remove", "without", "switch to", "version",
                              "바꿔", "바꾸", "으로 해", "로 해", "다시", "대신", "더 길게", "더 짧게", "길게", "짧게", "느리게", "빠르게", "추가", "넣어", "빼",
                              "버전", "고쳐", "수정"]
        guard lex.has(cues) || VideoVocabulary.anotherWords.contains(where: { text.lowercased().contains($0) }) else { return false }
        // A request naming a new video with its own subject is a new video ("make another video of a dog").
        let fresh: Bool = lex.has(["new video", "another video", "a video of", "새 영상", "새로운 영상", "영상 하나 더"])
        return !fresh
    }

    /// The brief changed by an edit: everything the edit states replaces what was there,
    /// "longer"/"shorter" stretch the length, new characters are added when asked to add.
    public func applying(_ edit: VideoBrief) -> VideoBrief {
        var b = self
        let s: Set<String> = edit.stated
        let lex = Lexed(edit.request)
        let lower: String = edit.request.lowercased()
        if s.contains("style") { b.style = edit.style }
        if s.contains("seconds") {
            b.seconds = edit.seconds
        } else if lex.has(VideoVocabulary.longerWords) {
            b.seconds = (seconds * 1.5).clamped(2, Self.maxSeconds)
        } else if lex.has(VideoVocabulary.shorterWords) {
            b.seconds = (seconds * 0.6).clamped(2, Self.maxSeconds)
        }
        if s.contains("aspect") { b.aspect = edit.aspect }
        if s.contains("height") { b.height = edit.height }
        if s.contains("fps") { b.fps = edit.fps }
        if s.contains("actors") {
            let adding: Bool = lex.has(["add", "also", "too", "as well", "with a", "추가", "넣어", "도 나오", "도 넣", "함께"])
            if adding {
                for a in edit.actors where !b.actors.contains(where: { $0.kind == a.kind }) { b.actors.append(a) }
            } else {
                b.actors = edit.actors
            }
        }
        // "without the dog" / "강아지 빼고".
        if lex.has(["without", "remove", "no more", "get rid of", "빼", "없이", "지워"]) {
            for a in edit.actors { b.actors.removeAll { $0.kind == a.kind } }
        }
        if s.contains("actions") { b.actions = edit.actions }
        if s.contains("setting") { b.setting = edit.setting }
        if s.contains("timeOfDay") { b.timeOfDay = edit.timeOfDay }
        if s.contains("weather") { b.weather = edit.weather }
        if s.contains("mood") { b.mood = edit.mood }
        if s.contains("camera") { b.camera = edit.camera }
        if s.contains("title") { b.title = edit.title }
        if s.contains("caption") { b.caption = edit.caption }
        if s.contains("narration") {
            b.narration = edit.narration
            if edit.narrationText != nil { b.narrationText = edit.narrationText }
        }
        if lex.has(["no narration", "without narration", "내레이션 없이", "내레이션 빼", "나레이션 빼", "나레이션 없이"]) { b.narration = false }
        if s.contains("captions") { b.captions = edit.captions }
        if s.contains("music") { b.music = edit.music }
        if s.contains("genre") { b.genre = edit.genre }
        if s.contains("soundEffects") { b.soundEffects = edit.soundEffects }
        if s.contains("speed") { b.speed = edit.speed }
        if s.contains("story") { b.story = edit.story }
        if s.contains("source") { b.source = edit.source }
        if VideoVocabulary.anotherWords.contains(where: { lower.contains($0) }) || s.isEmpty {
            b.seed = seed &+ 0x9E37_79B9
        }
        b.stated = stated.union(s)
        b.request = request + " · " + edit.request
        b.topic = Self.topic(request, brief: b)
        return b
    }

    public init(request: String = "", korean: Bool = false, style: Style = .toon3D, seconds: Double = 8, aspect: Aspect = .landscape, height: Int = 720, fps: Int = 30, actors: [Actor] = [], actions: [String] = [], setting: String = "", timeOfDay: String = "", weather: String = "", mood: String = "", camera: String = "", title: String? = nil, caption: String? = nil, narration: Bool = false, narrationText: String? = nil, captions: Bool = false, music: Bool = true, genre: String? = nil, soundEffects: Bool = true, speed: Double = 1, story: Bool = false, source: Source = .procedural, topic: String = "", seed: UInt64 = 0, stated: Set<String> = []) {
        self.request = request
        self.korean = korean
        self.style = style
        self.seconds = seconds
        self.aspect = aspect
        self.height = height
        self.fps = fps
        self.actors = actors
        self.actions = actions
        self.setting = setting
        self.timeOfDay = timeOfDay
        self.weather = weather
        self.mood = mood
        self.camera = camera
        self.title = title
        self.caption = caption
        self.narration = narration
        self.narrationText = narrationText
        self.captions = captions
        self.music = music
        self.genre = genre
        self.soundEffects = soundEffects
        self.speed = speed
        self.story = story
        self.source = source
        self.topic = topic
        self.seed = seed
        self.stated = stated
    }
}

extension Lexed {
    /// Does any of the phrases occur?
    public func has(_ words: [String]) -> Bool { !spans(of: words).isEmpty }
}
