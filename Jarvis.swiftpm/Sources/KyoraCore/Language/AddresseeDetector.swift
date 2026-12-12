import Foundation

/// Is the user talking to Kyora, or to someone else in the room (a person, a phone call)?
///
/// People rarely say "Kyora" before every sentence, so the name alone cannot decide. Like a
/// person in the room, Kyora weighs several cues and answers only speech meant for it:
/// - the words: its name as a vocative ("Kyora, …", "쿄라야"), someone else's name or title
///   ("Mom, …", "민수야", "여보"), requests and questions an assistant gets ("open YouTube",
///   "몇 시야?"), small talk, stories and backchannels people say to each other ("I went to…",
///   "밥 먹었어?", "yeah"), and Kyora talked *about* rather than *to* ("Kyora is so cool");
/// - the conversation: Kyora just spoke or asked a question, the topic continues, the user has
///   just woken it, or the user has been talking with someone else for a while;
/// - the voice: whether it sounds like the voice that usually talks to Kyora, or another voice;
/// - the eyes (optional camera): whether the user looks at the screen while speaking;
/// - a phone call in progress.
///
/// The cues are combined by a small logistic model whose weights start from sensible defaults
/// and learn from corrections ("I was talking to you" / "너한테 한 말 아니야").
public struct AddresseeDetector: Codable, Equatable {
    public enum Mode: String, Codable, CaseIterable {
        /// Weigh every cue (the default).
        case smart
        /// Only speech that names Kyora, answers its question or continues a conversation just held with it.
        case nameOnly
        /// Everything heard while awake (how Kyora behaved before this detector).
        case everything
    }

    /// Where the user looked while speaking (front camera, optional).
    public enum Attention: String, Codable {
        case unknown, lookingAtScreen, lookingAway, noFace
    }

    /// What is going on around the utterance.
    public struct Context {
        public var jarvisSpeaking = false
        /// Seconds since Kyora last finished speaking (large when it hasn't spoken).
        public var secondsSinceJarvisSpoke: Double = 999
        /// Kyora's last reply ended in a question.
        public var jarvisAskedQuestion = false
        /// Kyora waits for a yes or no.
        public var pendingConfirmation = false
        public var lastJarvisReply = ""
        /// The last utterance that was meant for Kyora, and how long ago.
        public var lastDirected = ""
        public var secondsSinceLastDirected: Double = 999
        public var secondsSinceWake: Double = 999
        /// Utterances judged to be for someone else in the last half minute.
        public var recentlyForOthers = 0
        /// The voice signature heard another speaker recently.
        public var otherVoiceRecently = false
        /// 0…1: how much this utterance sounds like the voice that talks to Kyora (nil = unknown).
        public var voiceMatch: Double?
        public var attention: Attention = .unknown
        public var onCall = false
        public var mediaPlaying = false
        /// Names of people the user knows (contacts), for vocatives such as "Sarah, …" / "민수야".
        public var knownNames: [String] = []
        /// The command grammar's confidence for this text (nil: the detector parses it itself).
        public var commandConfidence: Double?

        public init(jarvisSpeaking: Bool = false, secondsSinceJarvisSpoke: Double = 999, jarvisAskedQuestion: Bool = false, pendingConfirmation: Bool = false, lastJarvisReply: String = "", lastDirected: String = "", secondsSinceLastDirected: Double = 999, secondsSinceWake: Double = 999, recentlyForOthers: Int = 0, otherVoiceRecently: Bool = false, voiceMatch: Double? = nil, attention: Attention = .unknown, onCall: Bool = false, mediaPlaying: Bool = false, knownNames: [String] = [], commandConfidence: Double? = nil) {
            self.jarvisSpeaking = jarvisSpeaking
            self.secondsSinceJarvisSpoke = secondsSinceJarvisSpoke
            self.jarvisAskedQuestion = jarvisAskedQuestion
            self.pendingConfirmation = pendingConfirmation
            self.lastJarvisReply = lastJarvisReply
            self.lastDirected = lastDirected
            self.secondsSinceLastDirected = secondsSinceLastDirected
            self.secondsSinceWake = secondsSinceWake
            self.recentlyForOthers = recentlyForOthers
            self.otherVoiceRecently = otherVoiceRecently
            self.voiceMatch = voiceMatch
            self.attention = attention
            self.onCall = onCall
            self.mediaPlaying = mediaPlaying
            self.knownNames = knownNames
            self.commandConfidence = commandConfidence
        }
    }

    public struct Verdict: Equatable {
        public var directed: Bool
        public var probability: Double
        /// The cues that weighed most, strongest first (keys of `AddresseeDetector.cueNames`).
        public var cues: [String]
        public var features: [String: Double]
        /// Whom the speech seemed to address instead ("엄마", "Sarah"), if anyone.
        public var otherAddressee: String?
        /// The name decided it ("Kyora, …"), so the cues needn't be learned from.
        public var namedJarvis: Bool

        public init(directed: Bool, probability: Double, cues: [String], features: [String: Double], otherAddressee: String? = nil, namedJarvis: Bool) {
            self.directed = directed
            self.probability = probability
            self.cues = cues
            self.features = features
            self.otherAddressee = otherAddressee
            self.namedJarvis = namedJarvis
        }
    }

    public enum Correction: Equatable {
        /// "I was talking to you" / "너한테 한 말이야": the last speech set aside was for Kyora.
        case wasForJarvis
        /// "I wasn't talking to you" / "너한테 한 말 아니야": the last speech answered was not.
        case notForJarvis
    }

    public var mode: Mode = .smart
    public var bias: Double = AddresseeDetector.defaultBias
    public var weights: [String: Double] = AddresseeDetector.defaultWeights
    /// How many corrections the model has learned from.
    public var corrections = 0
    public var threshold: Double = 0.5
    /// Sentences the user corrected, word for word (normalised): judged as corrected next time.
    public var remembered: [String: Bool] = [:]
    public var rememberedOrder: [String] = []

    public init(mode: Mode = .smart) {
        self.mode = mode
    }

    private enum CodingKeys: String, CodingKey {
        case mode, bias, weights, corrections, threshold, remembered, rememberedOrder
    }

    /// Tolerant of saved states from other versions (missing keys keep their defaults).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = (try? c.decodeIfPresent(Mode.self, forKey: .mode)) ?? .smart
        bias = (try? c.decodeIfPresent(Double.self, forKey: .bias)) ?? Self.defaultBias
        var w: [String: Double] = Self.defaultWeights
        let saved: [String: Double] = (try? c.decodeIfPresent([String: Double].self, forKey: .weights)) ?? [:]
        for (key, value) in saved where w[key] != nil { w[key] = value }
        weights = w
        corrections = (try? c.decodeIfPresent(Int.self, forKey: .corrections)) ?? 0
        threshold = (try? c.decodeIfPresent(Double.self, forKey: .threshold)) ?? 0.5
        remembered = (try? c.decodeIfPresent([String: Bool].self, forKey: .remembered)) ?? [:]
        rememberedOrder = (try? c.decodeIfPresent([String].self, forKey: .rememberedOrder)) ?? []
    }

    /// The sentence as remembered phrases are keyed: its words, lower case.
    public static func phraseKey(_ text: String) -> String {
        VoiceGate.tokens(text).joined(separator: " ")
    }

    // MARK: Model

    public static let defaultBias: Double = -0.35
    public static let defaultWeights: [String: Double] = [
        "name": 4.0, "nameMention": 0.8, "thirdPerson": -2.6,
        "command": 3.0, "request": 1.6, "question": 1.1, "assistantTopic": 1.0,
        "otherAddressee": -4.0, "chatter": -1.6, "backchannel": -1.4, "narrative": -1.4,
        "humanActivity": -1.2, "long": -1.0, "trailing": -0.6,
        "followUp": 1.4, "askedQuestion": 1.2, "confirmationAnswer": 4.0, "backchannelAnswer": 2.4,
        "topic": 1.2, "recentDirected": 0.5, "justWoke": 2.0,
        "conversationOthers": -1.4, "otherVoice": -1.2, "voiceMatch": 1.0, "looking": 1.6,
        "onCall": -3.5, "media": -0.4, "plain": 0,
    ]

    /// Short human-readable names of the cues (for the input check and the status line).
    public static let cueNames: [String: (en: String, ko: String)] = [
        "name": ("my name", "제 이름"), "nameMention": ("mentions me", "제 언급"), "thirdPerson": ("talking about me", "저에 대한 이야기"),
        "command": ("a command", "명령"), "request": ("a request", "부탁"), "question": ("a question", "질문"),
        "assistantTopic": ("my kind of topic", "제가 다루는 주제"), "otherAddressee": ("someone else's name", "다른 분 호칭"),
        "chatter": ("small talk", "잡담"), "backchannel": ("a short reply", "맞장구"), "narrative": ("a story", "이야기"),
        "humanActivity": ("something for a person", "사람에게 할 일"), "long": ("long speech", "긴 말"),
        "trailing": ("unfinished", "말이 이어짐"), "followUp": ("right after I spoke", "제 말 직후"),
        "askedQuestion": ("my question", "제 질문"), "confirmationAnswer": ("an answer to me", "제게 하신 대답"),
        "backchannelAnswer": ("an answer to me", "제게 하신 대답"), "topic": ("same topic", "같은 주제"),
        "recentDirected": ("our conversation", "대화 중"), "justWoke": ("just woke me", "방금 깨우심"),
        "conversationOthers": ("talking with others", "다른 분과 대화 중"), "otherVoice": ("another voice", "다른 목소리"),
        "voiceMatch": ("your voice", "목소리"), "looking": ("where you looked", "시선"),
        "onCall": ("a phone call", "통화 중"), "media": ("media playing", "미디어 재생 중"),
        "plain": ("a plain remark", "평범한 말"), "remembered": ("you corrected me before", "전에 바로잡아 주신 말"),
    ]

    public static func cueName(_ key: String, korean: Bool) -> String {
        guard let n = cueNames[key] else { return key }
        return korean ? n.ko : n.en
    }

    public func probability(_ features: [String: Double]) -> Double {
        var z: Double = bias
        for (key, value) in features { z += (weights[key] ?? 0) * value }
        return 1 / (1 + exp(-z))
    }

    // MARK: Judging

    public func judge(_ text: String, context c: Context) -> Verdict {
        let a = Self.analyze(text, knownNames: c.knownNames)
        var f: [String: Double] = a.lexical
        // The grammar is generous (it runs on speech already known to be for Kyora): its looser
        // matches (below 0.85) count for less here.
        let command: Double = c.commandConfidence ?? Self.commandConfidence(text)
        if command >= 0.85 {
            f["command"] = min(1, command)
        } else if command > 0.5 {
            f["command"] = command - 0.5
        }

        // The conversation.
        let spoke: Double = c.jarvisSpeaking ? 0 : c.secondsSinceJarvisSpoke
        if spoke < 12 { f["followUp"] = max(0, 1 - spoke / 12) }
        let askedRecently: Bool = (c.jarvisAskedQuestion || c.pendingConfirmation) && spoke < 15
        if askedRecently { f["askedQuestion"] = 1 }
        if c.pendingConfirmation && ConfirmationReply.classify(text) != nil { f["confirmationAnswer"] = 1 }
        if askedRecently && a.lexical["backchannel"] != nil { f["backchannelAnswer"] = 1 }
        var overlap: Double = 0
        if spoke < 60 { overlap = max(overlap, Self.contentOverlap(text, c.lastJarvisReply)) }
        if c.secondsSinceLastDirected < 60 { overlap = max(overlap, Self.contentOverlap(text, c.lastDirected)) }
        if overlap > 0.15 { f["topic"] = min(1, overlap) }
        if c.secondsSinceLastDirected < 20 { f["recentDirected"] = max(0, 1 - c.secondsSinceLastDirected / 20) }
        if c.secondsSinceWake < 12 { f["justWoke"] = 1 }
        if c.recentlyForOthers > 0 { f["conversationOthers"] = min(1, Double(c.recentlyForOthers) / 2) }

        // The voice, the eyes and the phone.
        if c.otherVoiceRecently { f["otherVoice"] = 1 }
        if let m = c.voiceMatch { f["voiceMatch"] = max(-1, min(1, 2 * m - 1)) }
        switch c.attention {
        case .lookingAtScreen: f["looking"] = 1
        case .lookingAway: f["looking"] = -1
        case .noFace: f["looking"] = -0.4
        case .unknown: break
        }
        if c.onCall { f["onCall"] = 1 }
        if c.mediaPlaying { f["media"] = 1 }

        var p: Double = probability(f)
        let named: Bool = a.vocative
        if named { p = max(p, 0.97) }
        let stop: Bool = VoiceGate.isStopCommand(text) && (c.jarvisSpeaking || spoke < 10)
        if stop { p = max(p, 0.9) }

        var directed: Bool
        var cueKeys: [String] = []
        switch mode {
        case .everything:
            directed = true
        case .nameOnly:
            let answer: Bool = f["confirmationAnswer"] != nil || (askedRecently && spoke < 8)
            let continuing: Bool = spoke < 6 && c.secondsSinceLastDirected < 30
            directed = named || stop || answer || continuing || c.secondsSinceWake < 8
        case .smart:
            if c.onCall && !named {
                directed = false
            } else if a.strongOther && !named {
                // "Sarah, …" / "민수야, …": said to that person, whatever follows.
                directed = false
                p = min(p, 0.1)
            } else {
                directed = p >= threshold
            }
            if !named, let corrected = remembered[Self.phraseKey(text)] {
                directed = corrected
                p = corrected ? max(p, 0.9) : min(p, 0.1)
                cueKeys.append("remembered")
            }
        }
        // A plain loop: the chained map/filter/sorted version took seconds to type-check.
        var weighted: [(key: String, weight: Double)] = []
        for key in f.keys {
            let w: Double = Double(weights[key] ?? 0)
            let v: Double = Double(f[key] ?? 0)
            let weight: Double = Swift.abs(w * v)
            if weight > 0.3 { weighted.append((key: key, weight: weight)) }
        }
        weighted.sort { (a: (key: String, weight: Double), b: (key: String, weight: Double)) -> Bool in a.weight > b.weight }
        for item in weighted { cueKeys.append(item.key) }
        let cues: [String] = Array(cueKeys.prefix(3))
        return Verdict(directed: directed, probability: p, cues: cues, features: f, otherAddressee: a.otherAddressee, namedJarvis: named)
    }

    // MARK: Learning

    /// Learn from a correction: the speech with these cues was (or was not) meant for Kyora.
    /// A few small steps, so the same speech is judged right next time without one example
    /// overturning everything else; weights also drift slowly back towards the defaults.
    public mutating func learn(_ features: [String: Double], directed: Bool, text: String? = nil) {
        if let text {
            let key = Self.phraseKey(text)
            if !key.isEmpty {
                if remembered[key] == nil { rememberedOrder.append(key) }
                remembered[key] = directed
                while rememberedOrder.count > 300 {
                    remembered[rememberedOrder.removeFirst()] = nil
                }
            }
        }
        defer { corrections += 1 }
        guard !features.isEmpty else { return }
        let target: Double = directed ? 1 : 0
        for _ in 0..<6 {
            let p = probability(features)
            let wrong: Bool = directed ? p < threshold + 0.15 : p > threshold - 0.15
            guard wrong else { break }
            let error: Double = target - p
            for (key, value) in features {
                let old: Double = weights[key] ?? 0
                let start: Double = Self.defaultWeights[key] ?? 0
                let step: Double = 0.6 * error * value
                // At most ±3 away from the default for any cue.
                weights[key] = max(start - 3, min(start + 3, old + step))
            }
            bias = max(Self.defaultBias - 1.5, min(Self.defaultBias + 1.5, bias + 0.15 * error))
        }
        for (key, value) in weights {
            let start: Double = Self.defaultWeights[key] ?? 0
            weights[key] = value + 0.02 * (start - value)
        }
    }

    public mutating func resetLearning() {
        bias = Self.defaultBias
        weights = Self.defaultWeights
        corrections = 0
        remembered = [:]
        rememberedOrder = []
    }

    /// "I was talking to you" / "I wasn't talking to you" and their Korean forms.
    public static func correction(_ text: String) -> Correction? {
        let t: String = " " + VoiceGate.tokens(text).joined(separator: " ") + " "
        let compact: String = text.replacingOccurrences(of: " ", with: "")
        let notEnglish: [String] = [" wasn t talking to you ", " wasnt talking to you ", " was not talking to you ", " not talking to you ",
                                    " not you kyora ", " wasn t for you ", " wasnt for you ", " was not for you ", " not for you ",
                                    " i wasn t asking you ", " i wasnt asking you ", " not asking you ", " i m not talking to you ",
                                    " im not talking to you ", " i am not talking to you ", " stay out of it "]
        if notEnglish.contains(where: { t.contains($0) }) { return .notForJarvis }
        let notKorean: [String] = ["너한테한말아니", "너한테한거아니", "너한테말한거아니", "너한테말한게아니", "너말고", "쿄라말고",
                                   "너한테안했", "너한테하는말아니", "너보고한말아니", "너한테한소리아니", "끼어들지마"]
        if notKorean.contains(where: { compact.contains($0) }) { return .notForJarvis }
        let yesEnglish: [String] = [" i was talking to you ", " i m talking to you ", " im talking to you ", " i am talking to you ",
                                    " that was for you ", " it was for you ", " i was asking you ", " i m asking you ", " im asking you ",
                                    " i meant you ", " talking to you kyora ", " that one was for you "]
        if yesEnglish.contains(where: { t.contains($0) }) { return .wasForJarvis }
        let yesKorean: [String] = ["너한테한말이야", "너한테한말이에요", "너한테한거야", "너한테말한거야", "너한테하는말이야", "너보고한말이야",
                                   "너한테한소리야", "쿄라한테한말이야", "너한테물어본거야", "너한테물어본건데", "너한테한말인데", "너한테말한건데"]
        if yesKorean.contains(where: { compact.contains($0) }) { return .wasForJarvis }
        return nil
    }

    // MARK: Words

    public struct Analysis {
        public var lexical: [String: Double] = [:]
        public var vocative = false
        public var otherAddressee: String?
        /// Someone else was plainly called ("Sarah, …", "민수야", "여보"), not just named.
        public var strongOther = false

        public init(lexical: [String: Double] = [:], vocative: Bool = false, otherAddressee: String? = nil, strongOther: Bool = false) {
            self.lexical = lexical
            self.vocative = vocative
            self.otherAddressee = otherAddressee
            self.strongOther = strongOther
        }
    }

    public static func commandConfidence(_ text: String) -> Double {
        let parsed = CommandGrammar().parse(text)
        return parsed.isEmpty ? 0 : Double(parsed.confidence)
    }

    /// The word cues of one utterance.
    public static func analyze(_ text: String, knownNames: [String] = []) -> Analysis {
        var out = Analysis()
        let trimmed: String = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let words: [String] = VoiceGate.tokens(trimmed)
        guard !words.isEmpty else { return out }
        let raw: [String] = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let spaced: String = " " + words.joined(separator: " ") + " "
        let korean: Bool = Hangul.hangulRatio(trimmed) > 0.2

        // Kyora: called by name, or talked about.
        switch jarvisRole(words: words, raw: raw) {
        case .vocative:
            out.vocative = true
            out.lexical["name"] = 1
        case .mention:
            out.lexical["nameMention"] = 1
            out.lexical["thirdPerson"] = 1
        case .none:
            break
        }

        // Someone else called by name or title.
        if !out.vocative, let other = otherAddressee(words: words, raw: raw, knownNames: knownNames) {
            out.otherAddressee = other.name
            out.strongOther = other.strong
            out.lexical["otherAddressee"] = other.strong ? 1 : 0.45
        }

        if isRequest(words: words, spaced: spaced, text: trimmed) { out.lexical["request"] = 1 }
        if isQuestion(words: words, text: trimmed, korean: korean) { out.lexical["question"] = 1 }
        if containsAny(spaced, trimmed, assistantTopics) { out.lexical["assistantTopic"] = 1 }
        if containsAny(spaced, trimmed, chatterPhrases) || words.contains(where: { laughter.contains($0) }) { out.lexical["chatter"] = 1 }
        if containsAny(spaced, trimmed, narrativePhrases) { out.lexical["narrative"] = 1 }
        if containsAny(spaced, trimmed, humanActivities) { out.lexical["humanActivity"] = 1 }
        if words.count <= 3 && words.allSatisfy({ backchannels.contains($0) }) { out.lexical["backchannel"] = 1 }
        if words.count > 12 { out.lexical["long"] = min(1, Double(words.count - 12) / 20) }
        if let last = words.last, trailingWords.contains(last) || koreanTrailing.contains(where: { last.hasSuffix($0) && last.count > $0.count }) {
            out.lexical["trailing"] = 1
        }
        let telling: Set<String> = ["name", "nameMention", "otherAddressee", "request", "question", "assistantTopic", "chatter",
                                    "narrative", "humanActivity", "backchannel"]
        if !out.lexical.keys.contains(where: { telling.contains($0) }) { out.lexical["plain"] = 1 }
        return out
    }

    public enum JarvisRole { case vocative, mention, none }

    public static let jarvisNames: [String] = ["쿄라", "교라", "꾜라", "키오라", "큐라"]
    /// After "Kyora" these make it a sentence *about* Kyora ("Kyora is so cool").
    public static let thirdPersonVerbs: Set<String> = ["is", "was", "isn", "wasn", "can", "can't", "cannot", "won", "doesn", "didn", "has", "had", "will",
                                                "would", "should", "said", "says", "told", "thinks", "knows", "does", "did", "could", "likes",
                                                "hates", "keeps", "always", "never", "just", "really", "sounds", "seems", "looks", "talks",
                                                "got", "gets", "made", "makes", "isnt", "wasnt", "doesnt", "didnt", "cant", "wont"]
    public static let subjectPronouns: Set<String> = ["it", "there", "this", "that", "you", "i", "we", "he", "she", "they", "these", "those"]
    /// Before "Kyora" these make it a mention ("ask Kyora", "the Kyora app").
    public static let mentionLeads: Set<String> = ["ask", "tell", "about", "with", "to", "for", "the", "my", "our", "that", "this", "like", "call",
                                            "called", "named", "use", "using", "from", "of", "and", "is", "was", "said"]
    /// Particles that make "쿄라" the subject or object of a sentence about it.
    public static let koreanMentionParticles: [String] = ["가", "는", "를", "랑", "이랑", "한테", "에게", "도", "의", "처럼", "보다", "만", "이가", "이는", "께서"]

    public static func jarvisRole(words: [String], raw: [String]) -> JarvisRole {
        // Korean "쿄라" with or without particles.
        for (i, word) in raw.enumerated() {
            let w = word.trimmingCharacters(in: CharacterSet.punctuationCharacters)
            guard let name = jarvisNames.first(where: { w.hasPrefix($0) }) else { continue }
            let rest = String(w.dropFirst(name.count))
            if rest.isEmpty || ["야", "아", "님", "씨", "요"].contains(rest) {
                return .vocative
            }
            if koreanMentionParticles.contains(rest) { return .mention }
            // Glued to the command ("쿄라음악틀어줘"): at the start it is addressed.
            return i == 0 ? .vocative : .mention
        }
        for (i, w) in words.enumerated() where WakeWordMatcher.isAssistantName(w) && w.unicodeScalars.allSatisfy({ $0.isASCII }) {
            let next: String? = i + 1 < words.count ? words[i + 1] : nil
            let after: String? = i + 2 < words.count ? words[i + 2] : nil
            let previous: String? = i > 0 ? words[i - 1] : nil
            if i == 0 || (previous.map { ["hey", "ok", "okay", "hi", "yo", "oh", "please", "so", "well", "now"].contains($0) } ?? false) {
                guard let next else { return .vocative }
                if thirdPersonVerbs.contains(next) || next == "s" {
                    // "Kyora, is it raining?" / "Kyora, can you…" (inverted question) vs "Kyora is so cool".
                    if let after, subjectPronouns.contains(after) { return .vocative }
                    return .mention
                }
                return .vocative
            }
            if i == words.count - 1 {
                if let previous, mentionLeads.contains(previous) && previous != "you" { return .mention }
                return .vocative
            }
            if let previous, mentionLeads.contains(previous) { return .mention }
            if let next, thirdPersonVerbs.contains(next) { return .mention }
            return .vocative
        }
        return .none
    }

    /// Titles and words people call each other by.
    public static let englishVocatives: Set<String> = ["mom", "mum", "mommy", "mummy", "mama", "dad", "daddy", "papa", "honey", "babe", "baby",
                                                "sweetie", "sweetheart", "darling", "dear", "dude", "bro", "sis", "guys", "kids", "buddy",
                                                "grandma", "grandpa", "granny", "son", "kiddo", "mate", "love", "boss", "teacher", "doctor"]
    public static let koreanVocatives: [String] = ["엄마", "아빠", "여보", "자기야", "얘들아", "애들아", "형", "누나", "언니", "오빠", "선생님",
                                            "할머니", "할아버지", "아들", "딸", "얘야", "동생", "삼촌", "이모", "고모", "사장님", "부장님",
                                            "팀장님", "과장님", "대리님", "선배", "후배", "친구야", "애기야", "여보야", "자기", "아가"]
    /// Common words that start sentences; a first word that is none of these and is followed by a
    /// comma or a question to "you" is likely a person's name ("Sarah, can you…").
    public static let commonStarters: Set<String> = ["ok", "okay", "well", "so", "yes", "no", "now", "please", "hey", "hi", "hello", "oh", "alright",
                                              "right", "sure", "thanks", "thank", "sorry", "look", "listen", "wait", "actually", "also", "and",
                                              "but", "then", "first", "hmm", "um", "uh", "yeah", "maybe", "just", "good", "great", "cool",
                                              "fine", "anyway", "honestly", "seriously", "really", "what", "where", "when", "why", "how", "who",
                                              "which", "can", "could", "would", "will", "do", "does", "did", "is", "are", "am", "i", "you", "we",
                                              "they", "it", "this", "that", "there", "here", "let", "lets", "make", "open", "play", "show", "tell",
                                              "turn", "set", "go", "stop", "start", "morning", "evening", "night", "afternoon", "welcome", "excuse",
                                              "pardon", "kyora", "everyone", "everybody", "somebody", "someone", "nobody", "today", "tomorrow",
                                              "tonight", "yesterday", "again", "once", "if", "because", "since", "after", "before", "while",
                                              "okay", "wow", "huh", "nope", "yep", "true", "exactly", "perfect", "nice", "awesome", "please",
                                              "remind", "find", "search", "call", "text", "send", "give", "take", "put", "add", "create", "build",
                                              "draw", "write", "read", "check", "help", "pause", "resume", "skip", "next", "previous", "louder",
                                              "quieter", "mute", "unmute", "close", "clear", "delete", "remove", "move", "rotate", "clone", "save"]

    /// Words that make a title the subject of the sentence rather than the person spoken to
    /// ("Mom said…", "Dad is…").
    public static let subjectVerbs: Set<String> = ["said", "says", "is", "was", "wants", "wanted", "called", "told", "made", "has", "had", "will",
                                            "would", "can", "could", "likes", "needs", "thinks", "knows", "s", "and", "doesn", "didn",
                                            "isn", "wasn", "loves", "hates", "went", "gets", "got", "asked", "bought", "sent"]
    /// Nouns that follow a title as "its owner's …" ("엄마 생일", "아빠 차"): then the title may not be a call.
    public static let possessedNouns: [String] = ["생일", "전화", "번호", "사진", "노래", "집", "차", "일정", "선물", "이름", "폰", "핸드폰", "휴대폰",
                                           "연락처", "주소", "회사", "가게", "방", "책", "옷", "약", "병원", "카톡", "메시지", "문자", "생신",
                                           "결혼", "기념일", "친구", "직장", "학교", "계좌", "카드", "가방", "안경"]
    /// Korean titles that are only ever used to call someone.
    public static let alwaysVocative: Set<String> = ["여보", "자기야", "얘들아", "애들아", "얘야", "친구야", "애기야", "여보야", "아가"]

    /// Someone other than Kyora called by name or title, and whether plainly (a comma, "hey",
    /// a vocative ending) or only possibly (a bare title at the start: "엄마 …" can also be
    /// "mom's …").
    public static func otherAddressee(words: [String], raw: [String], knownNames: [String]) -> (name: String, strong: Bool)? {
        guard let first = words.first else { return nil }
        let names: Set<String> = Set(knownNames.map { $0.lowercased() }.filter { $0.count >= 2 })
        let rawFirst: String = raw.first ?? ""
        let comma: Bool = rawFirst.hasSuffix(",")
        let possessive: Bool = rawFirst.lowercased().hasSuffix("'s") || rawFirst.lowercased().hasSuffix("’s")
        let second: String? = words.count >= 2 ? words[1] : nil

        // English: "Mom, …" / "Sarah, …" / "hey John" / "Sarah can you …" / "…, honey".
        if first.unicodeScalars.allSatisfy({ $0.isASCII }) && !possessive {
            if englishVocatives.contains(first) || names.contains(first), let second {
                if comma { return (first, true) }
                if !subjectVerbs.contains(second) { return (first, englishVocatives.contains(first) ? false : true) }
            }
            if ["hey", "hi", "yo", "oh"].contains(first), let second, !WakeWordMatcher.isAssistantName(second) {
                if englishVocatives.contains(second) || names.contains(second) { return (second, true) }
                let rawSecond: String = raw.count >= 2 ? raw[1] : ""
                if !commonStarters.contains(second) && second.count >= 3 && second.unicodeScalars.allSatisfy({ $0.isASCII })
                    && rawSecond.first?.isUppercase == true {
                    return (second, true)
                }
            }
            if first.count >= 3, !commonStarters.contains(first), !WakeWordMatcher.isAssistantName(first), rawFirst.first?.isUppercase == true {
                let question: Bool = words.count >= 3 && ["can", "could", "would", "will", "do", "did", "are", "have"].contains(words[1])
                    && ["you", "u"].contains(words[2])
                if comma || question { return (first, true) }
            }
        }
        if let last = words.last, words.count >= 3, englishVocatives.contains(last) || names.contains(last) {
            let previousRaw: String = raw.count >= 2 ? raw[raw.count - 2] : ""
            if previousRaw.hasSuffix(",") { return (last, true) }
        }
        // Korean titles ("엄마", "여보", "선생님") at the start.
        let firstWord: String = rawFirst.trimmingCharacters(in: CharacterSet.punctuationCharacters)
        for title in koreanVocatives {
            guard firstWord == title || firstWord.hasPrefix(title) else { continue }
            let rest: String = String(firstWord.dropFirst(title.count))
            if alwaysVocative.contains(title) && (rest.isEmpty || rest == "야" || rest == "아") { return (title, true) }
            if rest == "야" || rest == "아" || (rest.isEmpty && comma) { return (title, true) }
            if rest.isEmpty && raw.count >= 2 {
                // "엄마 생일 …" (mom's birthday) can be about her; "엄마 이거 봐" calls her.
                let next: String = raw[1].trimmingCharacters(in: CharacterSet.punctuationCharacters)
                let about: Bool = possessedNouns.contains { next.hasPrefix($0) }
                return (title, !about)
            }
        }
        // A known name: "민수야", "민수 씨", "민수 님".
        for name in names where !name.unicodeScalars.allSatisfy({ $0.isASCII }) {
            if firstWord == name + "야" || firstWord == name + "아" || firstWord == name + "씨" || firstWord == name + "님" { return (name, true) }
            if firstWord == name, raw.count >= 2 {
                let next: String = raw[1].trimmingCharacters(in: CharacterSet.punctuationCharacters)
                return (name, comma || ["씨", "님", "야", "아"].contains(next))
            }
        }
        // A Korean given name with the vocative 야/아 ("민수야", "지민아"): 야 follows a vowel, 아 a consonant.
        if let name = koreanVocativeName(firstWord), raw.count >= 2 { return (name, true) }
        return nil
    }

    /// Words ending in 야/아 that are not someone's name.
    public static let notVocatives: Set<String> = ["아니야", "그거야", "이거야", "저거야", "어디야", "누구야", "언제야", "얼마야", "진짜야", "정말야",
                                            "최고야", "뭐야", "다야", "나야", "너야", "쟤야", "걔야", "그래야", "해야", "가야", "와야", "봐야",
                                            "돼야", "줘야", "써야", "괜찮아", "귀찮아", "좋아", "싫어", "같아", "많아", "맞아", "알아", "앉아",
                                            "찾아", "닫아", "받아", "살아", "참아", "잡아", "놓아", "낮아", "높아", "작아", "얇아", "넓아", "짧아",
                                            "밝아", "맑아", "몰라", "아파", "바빠", "기뻐", "슬퍼", "배고파", "졸려", "따라", "보라", "그만해",
                                            "시작이야", "마지막이야", "처음이야", "내일이야", "오늘이야", "어제야", "지금이야", "여기야", "거기야",
                                            "저기야", "이쪽이야", "저쪽이야", "맞나", "어쩌라고야", "이따가야", "바보야", "멍청아"]

    public static func koreanVocativeName(_ word: String) -> String? {
        guard word.count >= 3, word.count <= 4, !notVocatives.contains(word) else { return nil }
        guard let ending = word.last, ending == "야" || ending == "아" else { return nil }
        let stem: String = String(word.dropLast())
        guard stem.count >= 2, stem.count <= 3, stem.allSatisfy({ Hangul.isSyllable($0) }) else { return nil }
        if stem.hasSuffix("잖") || stem.hasSuffix("는") || stem.hasSuffix("거") || stem.hasSuffix("이") && ending == "야" && stem.count == 2 { return nil }
        guard let last = stem.last, let hasFinal = Hangul.hasFinalConsonant(last) else { return nil }
        // 야 after an open syllable (민수야), 아 after a closed one (지민아).
        if ending == "야" && hasFinal { return nil }
        if ending == "아" && !hasFinal { return nil }
        // Verb and adjective forms ending in 아 (괜찮아, 좋아) end in ㅎ, ㄹ or double finals far more
        // often than names do; names rarely end in these.
        if ending == "아", let final = Hangul.finalConsonant(last), ["ㅎ", "ㄶ", "ㄺ", "ㄼ", "ㄾ", "ㅀ", "ㅄ", "ㅆ"].contains(final) { return nil }
        return stem
    }

    public static let englishRequestVerbs: Set<String> = ["open", "close", "play", "pause", "stop", "show", "tell", "give", "make", "create", "build",
                                                   "design", "generate", "draw", "render", "turn", "set", "start", "launch", "call", "text",
                                                   "message", "send", "search", "find", "look", "google", "remind", "add", "delete", "remove",
                                                   "clear", "take", "read", "write", "compose", "explain", "translate", "calculate", "convert",
                                                   "define", "describe", "summarize", "summarise", "list", "check", "increase", "decrease",
                                                   "raise", "lower", "mute", "unmute", "skip", "next", "repeat", "navigate", "schedule", "save",
                                                   "export", "clone", "move", "rotate", "scale", "zoom", "help", "wake", "record", "film",
                                                   "animate", "resume", "continue", "undo", "redo", "switch", "enable", "disable", "go"]
    public static let requestPhrases: [String] = [" can you ", " could you ", " would you ", " will you ", " please ", " i want you to ",
                                           " i need you to ", " i d like you to ", " show me ", " let me see ", " let me know ",
                                           " do you know ", " give me ", " tell me ", " find me ", " help me ", " remind me ",
                                           " can i get ", " i want to see ", " i want to hear ", " i want to watch ", " for me "]
    public static let koreanRequests: [String] = ["해줘", "해 줘", "해주세요", "해 주세요", "해줄래", "해 줄래", "해 줄 수", "해줄 수", "줘", "주세요",
                                           "줄래", "주실래요", "주시겠어요", "줄 수 있", "해봐", "해 봐", "보여", "알려", "틀어", "켜", "꺼",
                                           "열어", "만들어", "찾아", "검색", "읽어", "번역", "계산", "설정", "맞춰", "불러", "실행", "재생",
                                           "멈춰", "그려", "바꿔", "올려", "내려", "부탁", "만들자", "보여 줄래", "해 볼래", "해볼래"]

    public static func isRequest(words: [String], spaced: String, text: String) -> Bool {
        var i = 0
        while i < words.count - 1 && ["please", "hey", "ok", "okay", "now", "so", "and", "just", "kyora", "then"].contains(words[i]) { i += 1 }
        if englishRequestVerbs.contains(words[i]) && words.count >= 2 { return true }
        if requestPhrases.contains(where: { spaced.contains($0) }) { return true }
        return koreanRequests.contains { text.contains($0) }
    }

    public static let questionStarters: Set<String> = ["what", "whats", "when", "where", "wheres", "who", "whos", "why", "how", "hows", "which",
                                                "is", "are", "am", "do", "does", "did", "can", "could", "will", "would", "should", "shall",
                                                "may", "have", "has", "was", "were", "isn", "aren", "don", "doesn", "won"]
    public static let koreanQuestionWords: [String] = ["뭐", "무엇", "언제", "어디", "누구", "왜", "얼마", "몇", "어떻게", "어때", "무슨", "어느", "어떤"]
    public static let koreanQuestionEndings: [String] = ["까", "니", "나요", "가요", "죠", "지", "래", "냐", "야?", "어?", "아?", "요?", "까요", "는지"]

    public static func isQuestion(words: [String], text: String, korean: Bool) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.hasSuffix("?") { return true }
        if let first = words.first, questionStarters.contains(first), words.count >= 2, !korean { return true }
        guard korean else { return false }
        if koreanQuestionWords.contains(where: { trimmed.contains($0) }) { return true }
        let end = trimmed.trimmingCharacters(in: CharacterSet.punctuationCharacters)
        return koreanQuestionEndings.contains { end.hasSuffix($0.replacingOccurrences(of: "?", with: "")) && $0.count <= 2 }
    }

    public static let assistantTopics: [String] = [
        " weather ", " temperature ", " forecast ", " raining ", " rain ", " time ", " date ", " timer ", " alarm ", " reminder ",
        " calendar ", " schedule ", " music ", " song ", " songs ", " playlist ", " volume ", " brightness ", " battery ", " news ",
        " meaning ", " define ", " translate ", " calculate ", " plus ", " minus ", " divided ", " convert ", " percent ", " directions ",
        " map ", " search ", " google ", " youtube ", " wikipedia ", " recipe ", " how many ", " how much ", " how far ", " how long ",
        " who is ", " what is ", " cube ", " sphere ", " 3d ", " video ", " studio ", " game ", " app ", " program ", " code ",
        " picture ", " photo ", " camera ", " screen ", " file ", " document ", " model ", " design ", " website ", " weather's ",
        "날씨", "기온", "온도", "알림", "몇 시", "몇시", "시간", "날짜", "요일", "타이머", "알람", "미리 알림", "일정", "캘린더", "음악", "노래",
        "볼륨", "밝기", "배터리", "뉴스", "뜻", "번역", "계산", "더하기", "빼기", "곱하기", "나누기", "환율", "지도", "검색", "유튜브",
        "레시피", "큐브", "3D", "3d", "영상", "동영상", "비디오", "스튜디오", "게임", "프로그램", "코드", "사진", "카메라", "화면",
        "파일", "문서", "모델", "디자인", "웹사이트", "홈페이지",
    ]
    public static let chatterPhrases: [String] = [
        " oh my god ", " omg ", " no way ", " you know what ", " guess what ", " i mean ", " you know ", " like i said ",
        " i can t believe ", " did you see ", " did you hear ", " have you seen ", " how was your ", " how was school ",
        " how was work ", " what did you ", " where were you ", " where are you going ", " are you coming ", " love you ",
        " miss you ", " see you ", " talk to you later ", " we should ", " let s go ", " let s eat ", " come here ",
        " come on ", " hurry up ", " wait for me ", " i told you ", " that s so funny ", " so funny ", " shut the door ",
        "아 진짜", "진짜?", "대박", "헐", "있잖아", "그니까", "그러니까 내가", "내 말이", "뭐래", "미쳤", "웃기", "너 진짜",
        "얘가", "걔가", "쟤가", "그 사람", "어떡해", "왜 그래", "어디 가", "언제 와", "빨리 와", "같이 가", "가자", "먹자",
        "사랑해", "보고 싶어", "잘 자", "다녀올게", "다녀왔어", "갔다 올게", "왔어?", "뭐 해", "뭐 하고 있어", "어디야",
        "괜찮아?", "알았지", "그치?", "그렇지?", "아니 근데",
    ]
    public static let laughter: Set<String> = ["haha", "hahaha", "hahahaha", "lol", "lmao", "hehe", "하하", "하하하", "ㅋㅋ", "ㅋㅋㅋ", "ㅎㅎ", "크크", "히히"]
    public static let narrativePhrases: [String] = [
        " i went ", " i was ", " i had ", " i saw ", " i told ", " i said ", " he said ", " she said ", " they said ", " we went ",
        " we were ", " we had ", " yesterday ", " last night ", " last week ", " this morning i ", " my friend ", " my boss ",
        " my mom ", " my dad ", " my sister ", " my brother ", " my teacher ", " at work today ", " at school today ",
        " and then ", " he was ", " she was ", " they were ",
        "내가 어제", "어제 ", "그저께", "지난주", "아까 ", "했거든", "했는데", "했잖아", "했대", "했다고", "그랬어", "갔었", "봤었",
        "말했", "그랬더니", "그래서 내가", "우리 엄마", "우리 아빠", "회사에서", "학교에서", "있었어", "있었는데",
    ]
    public static let humanActivities: [String] = [
        " pass me ", " hand me ", " salt ", " pepper ", " dishes ", " dinner ", " lunch ", " breakfast ", " eat ", " ate ", " eating ",
        " hungry ", " homework ", " school ", " shower ", " bathroom ", " toilet ", " bedtime ", " pick me up ", " pick up the kids ",
        " drive ", " car keys ", " keys ", " wallet ", " the door ", " trash ", " garbage ", " laundry ", " groceries ", " coming home ",
        " home late ", " be home ", " go to bed ", " brush your teeth ",
        "밥", "먹었", "먹어", "먹자", "학교", "숙제", "회사", "출근", "퇴근", "샤워", "화장실", "설거지", "빨래", "청소", "쓰레기",
        "장 보", "운전", "차 키", "열쇠", "지갑", "문 좀", "데리러", "학원", "반찬", "저녁 먹", "점심 먹", "아침 먹", "늦어", "자러",
        "양치", "씻어",
    ]
    public static let backchannels: Set<String> = ["yeah", "yes", "yep", "yup", "no", "nope", "nah", "okay", "ok", "right", "sure", "really", "uh",
                                            "huh", "mhm", "cool", "nice", "great", "wow", "oh", "alright", "true", "exactly", "totally",
                                            "fine", "hmm", "thanks", "thank", "you", "awesome", "got", "it", "i", "see", "indeed", "agreed",
                                            "응", "어", "네", "예", "그래", "맞아", "진짜", "정말", "아니", "아니야", "오", "와", "헐", "대박",
                                            "그렇구나", "알았어", "알겠어", "오케이", "좋아", "고마워", "그치", "그럼", "아", "음", "그래요", "네네"]
    public static let trailingWords: Set<String> = ["and", "but", "so", "because", "or", "then", "like", "그리고", "근데", "그래서", "그러니까", "하고"]
    public static let koreanTrailing: [String] = ["는데", "인데", "니까", "거든"]

    public static func containsAny(_ spaced: String, _ text: String, _ phrases: [String]) -> Bool {
        for p in phrases {
            if p.hasPrefix(" ") || p.hasSuffix(" ") {
                if spaced.contains(p) { return true }
            } else if text.contains(p) {
                return true
            }
        }
        return false
    }

    /// Share of the utterance's content words that also appear in `other` (Korean particles ignored).
    public static func contentOverlap(_ text: String, _ other: String) -> Double {
        guard !other.isEmpty else { return 0 }
        let a: [String] = contentWords(text)
        let b: Set<String> = Set(contentWords(other))
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        let shared: Int = a.filter { b.contains($0) }.count
        return Double(shared) / Double(a.count)
    }

    public static let particles: [String] = ["에서", "으로", "한테", "에게", "이랑", "까지", "부터", "처럼", "보다", "을", "를", "이", "가", "은", "는",
                                      "에", "로", "도", "만", "의", "와", "과", "랑"]

    public static func contentWords(_ text: String) -> [String] {
        VoiceGate.tokens(text).compactMap { (w: String) -> String? in
            if VoiceGate.functionWords.contains(w) || w.count < 2 { return nil }
            var word = w
            if Hangul.hangulRatio(word) > 0.5 {
                for p in particles where word.hasSuffix(p) && word.count > p.count + 1 {
                    word = String(word.dropLast(p.count))
                    break
                }
            }
            return word
        }
    }
}
