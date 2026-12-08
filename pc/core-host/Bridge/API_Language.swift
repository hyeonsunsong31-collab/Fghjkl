import Foundation

// Language heuristics: command grammar, language detection, wake word, voice gate, addressee
// detection, confirmations, music/YouTube, numbers, fuzzy matching, Hangul keyboard.

struct TextParams: Codable { var text: String }
struct BoolResult: Codable { var value: Bool }
struct OptionalBool: Codable { var value: Bool? }
struct StringResult: Codable { var value: String }
struct OptionalString: Codable { var value: String? }
struct DoubleResult: Codable { var value: Double }
struct OptionalDouble: Codable { var value: Double? }

struct GrammarResultDTO: Codable {
    var commands: [Command]
    var language: DetectedLanguage
    var confidence: Float
}

extension HostState {
    private static let knownAppsLock = NSLock()
    nonisolated(unsafe) private static var knownApps: [String] = []

    struct KnownAppsParams: Codable { var names: [String] }
    struct DetectParams: Codable { var text: String; var previous: DetectedLanguage? }
    struct DetectResult: Codable { var language: DetectedLanguage; var confidence: Double; var hangulRatio: Double }
    struct WakeMatchDTO: Codable { var trailingCommand: String; var confidence: Double; var language: DetectedLanguage }
    struct OptionalWake: Codable { var value: WakeMatchDTO? }

    struct GateContextDTO: Codable {
        var jarvisSpeaking: Bool?
        var secondsSinceSpeechEnded: Double?
        var spokenRecently: String?
        var typing: Bool?
        var pushToTalk: Bool?
        var secondsSinceLastUtterance: Double?
        var lastUtterance: String?
        var userInterrupted: Bool?

        var core: VoiceGate.Context {
            var c = VoiceGate.Context()
            if let v = jarvisSpeaking { c.jarvisSpeaking = v }
            if let v = secondsSinceSpeechEnded { c.secondsSinceSpeechEnded = v }
            if let v = spokenRecently { c.spokenRecently = v }
            if let v = typing { c.typing = v }
            if let v = pushToTalk { c.pushToTalk = v }
            if let v = secondsSinceLastUtterance { c.secondsSinceLastUtterance = v }
            if let v = lastUtterance { c.lastUtterance = v }
            if let v = userInterrupted { c.userInterrupted = v }
            return c
        }
    }
    struct GateUtteranceParams: Codable { var text: String; var confidence: Double; var context: GateContextDTO }
    struct GateDecisionDTO: Codable { var accept: Bool; var reason: String? }
    struct GateBargeInParams: Codable { var partial: String; var context: GateContextDTO }
    struct EchoSimilarityParams: Codable { var heard: String; var spoken: String }

    struct AddresseeContextDTO: Codable {
        var jarvisSpeaking: Bool?
        var secondsSinceJarvisSpoke: Double?
        var jarvisAskedQuestion: Bool?
        var pendingConfirmation: Bool?
        var lastJarvisReply: String?
        var lastDirected: String?
        var secondsSinceLastDirected: Double?
        var secondsSinceWake: Double?
        var recentlyForOthers: Int?
        var otherVoiceRecently: Bool?
        var voiceMatch: Double?
        var attention: AddresseeDetector.Attention?
        var onCall: Bool?
        var mediaPlaying: Bool?
        var knownNames: [String]?
        var commandConfidence: Double?

        var core: AddresseeDetector.Context {
            var c = AddresseeDetector.Context()
            if let v = jarvisSpeaking { c.jarvisSpeaking = v }
            if let v = secondsSinceJarvisSpoke { c.secondsSinceJarvisSpoke = v }
            if let v = jarvisAskedQuestion { c.jarvisAskedQuestion = v }
            if let v = pendingConfirmation { c.pendingConfirmation = v }
            if let v = lastJarvisReply { c.lastJarvisReply = v }
            if let v = lastDirected { c.lastDirected = v }
            if let v = secondsSinceLastDirected { c.secondsSinceLastDirected = v }
            if let v = secondsSinceWake { c.secondsSinceWake = v }
            if let v = recentlyForOthers { c.recentlyForOthers = v }
            if let v = otherVoiceRecently { c.otherVoiceRecently = v }
            c.voiceMatch = voiceMatch
            if let v = attention { c.attention = v }
            if let v = onCall { c.onCall = v }
            if let v = mediaPlaying { c.mediaPlaying = v }
            if let v = knownNames { c.knownNames = v }
            c.commandConfidence = commandConfidence
            return c
        }
    }
    struct AddresseeCreateParams: Codable { var state: AddresseeDetector?; var mode: AddresseeDetector.Mode? }
    struct AddresseeJudgeParams: Codable { var h: String; var text: String; var context: AddresseeContextDTO }
    struct VerdictDTO: Codable {
        var directed: Bool
        var probability: Double
        var cues: [String]
        var features: [String: Double]
        var otherAddressee: String?
        var namedJarvis: Bool
    }
    struct AddresseeLearnParams: Codable { var h: String; var features: [String: Double]; var directed: Bool; var text: String? }
    struct AddresseeModeParams: Codable { var h: String; var mode: AddresseeDetector.Mode }
    struct AnalyzeParams: Codable { var text: String; var knownNames: [String]? }
    struct AnalysisDTO: Codable { var lexical: [String: Double]; var vocative: Bool; var otherAddressee: String?; var strongOther: Bool }
    struct CueNameParams: Codable { var key: String; var korean: Bool }

    struct YouTubeParseParams: Codable { var html: String; var limit: Int? }
    struct VideoDTO: Codable { var id: String; var title: String }
    struct YouTubeBestParams: Codable { var videos: [VideoDTO]; var query: String }
    struct ClockDTO: Codable { var hour: Int; var minute: Int }
    struct OptionalClock: Codable { var value: ClockDTO? }
    struct PairParams: Codable { var a: String; var b: String }
    struct KeyboardParams: Codable { var h: String; var key: String?; var text: String; var string: String? }
    struct KeyboardResult: Codable { var text: String }
    struct LayoutParams: Codable { var layout: String; var shifted: Bool }
    struct RowsResult: Codable { var rows: [[String]] }

    func registerLanguage() {
        // Grammar ------------------------------------------------------------------------------
        CommandGrammar.isKnownApp = { name in
            let n = name.lowercased().trimmingCharacters(in: .whitespaces)
            let compact = n.replacingOccurrences(of: " ", with: "")
            let apps = HostState.knownAppsLock.withLock { HostState.knownApps }
            for app in apps {
                if app == n || app.replacingOccurrences(of: " ", with: "") == compact { return true }
            }
            for app in apps where FuzzyMatch.similarity(app, n) >= 0.75 { return true }
            return false
        }
        rpc.on("grammar.setKnownApps") { (p: KnownAppsParams) -> Empty in
            HostState.knownAppsLock.withLock { HostState.knownApps = p.names.map { $0.lowercased() } }
            return Empty()
        }
        rpc.on("grammar.parse", .pure) { (p: TextParams) -> GrammarResultDTO in
            let r = CommandGrammar().parse(p.text)
            return GrammarResultDTO(commands: r.commands, language: r.language, confidence: r.confidence)
        }
        rpc.on("grammar.isSingleVideoRequest", .pure) { (p: TextParams) in BoolResult(value: CommandGrammar.isSingleVideoRequest(p.text)) }
        rpc.on("grammar.isSingleDesignRequest", .pure) { (p: TextParams) in BoolResult(value: CommandGrammar.isSingleDesignRequest(p.text)) }

        // Language detection -------------------------------------------------------------------
        rpc.on("lang.detect", .pure) { (p: DetectParams) -> DetectResult in
            let r = LanguageDetector.detect(p.text, previous: p.previous ?? .english)
            return DetectResult(language: r.language, confidence: r.confidence, hangulRatio: r.hangulRatio)
        }
        rpc.on("hangul.ratio", .pure) { (p: TextParams) in DoubleResult(value: Hangul.hangulRatio(p.text)) }

        // Wake word ----------------------------------------------------------------------------
        rpc.on("wake.match", .pure) { (p: TextParams) -> OptionalWake in
            OptionalWake(value: WakeWordMatcher().match(p.text).map { WakeMatchDTO(trailingCommand: $0.trailingCommand, confidence: $0.confidence, language: $0.language) })
        }
        rpc.on("wake.matchNamePrefix", .pure) { (p: TextParams) -> OptionalWake in
            OptionalWake(value: WakeWordMatcher().matchNamePrefix(p.text).map { WakeMatchDTO(trailingCommand: $0.trailingCommand, confidence: $0.confidence, language: $0.language) })
        }
        rpc.on("wake.isAssistantName", .pure) { (p: TextParams) in BoolResult(value: WakeWordMatcher.isAssistantName(p.text)) }

        // Voice gate ---------------------------------------------------------------------------
        rpc.on("gate.utterance", .pure) { (p: GateUtteranceParams) -> GateDecisionDTO in
            switch VoiceGate.utterance(p.text, confidence: p.confidence, context: p.context.core) {
            case .accept: return GateDecisionDTO(accept: true, reason: nil)
            case .drop(let reason): return GateDecisionDTO(accept: false, reason: reason)
            }
        }
        rpc.on("gate.bargeIn", .pure) { (p: GateBargeInParams) in BoolResult(value: VoiceGate.bargeIn(partial: p.partial, context: p.context.core)) }
        rpc.on("gate.isStopCommand", .pure) { (p: TextParams) in BoolResult(value: VoiceGate.isStopCommand(p.text)) }
        rpc.on("gate.containsBargeInWord", .pure) { (p: TextParams) in BoolResult(value: VoiceGate.containsBargeInWord(p.text)) }
        rpc.on("gate.addressed", .pure) { (p: TextParams) in BoolResult(value: VoiceGate.addressed(p.text)) }
        rpc.on("gate.echoSimilarity", .pure) { (p: EchoSimilarityParams) in DoubleResult(value: VoiceGate.echoSimilarity(p.heard, spoken: p.spoken)) }

        // Addressee detection (stateful: learns from corrections) ------------------------------
        rpc.on("addressee.create") { [unowned self] (p: AddresseeCreateParams) -> Handle in
            var d = p.state ?? AddresseeDetector()
            if let m = p.mode { d.mode = m }
            return self.store("addressee", Box(d))
        }
        rpc.on("addressee.judge") { [unowned self] (p: AddresseeJudgeParams) -> VerdictDTO in
            let d = try self.box(p.h, AddresseeDetector.self)
            let v = d.value.judge(p.text, context: p.context.core)
            return VerdictDTO(directed: v.directed, probability: v.probability, cues: v.cues, features: v.features,
                              otherAddressee: v.otherAddressee, namedJarvis: v.namedJarvis)
        }
        rpc.on("addressee.learn") { [unowned self] (p: AddresseeLearnParams) -> AddresseeDetector in
            let d = try self.box(p.h, AddresseeDetector.self)
            d.value.learn(p.features, directed: p.directed, text: p.text)
            return d.value
        }
        rpc.on("addressee.setMode") { [unowned self] (p: AddresseeModeParams) -> AddresseeDetector in
            let d = try self.box(p.h, AddresseeDetector.self)
            d.value.mode = p.mode
            return d.value
        }
        rpc.on("addressee.resetLearning") { [unowned self] (p: FreeParams) -> AddresseeDetector in
            let d = try self.box(p.h, AddresseeDetector.self)
            d.value.resetLearning()
            return d.value
        }
        rpc.on("addressee.state") { [unowned self] (p: FreeParams) -> AddresseeDetector in try self.box(p.h, AddresseeDetector.self).value }
        rpc.on("addressee.correction", .pure) { (p: TextParams) -> OptionalString in
            switch AddresseeDetector.correction(p.text) {
            case .wasForJarvis: return OptionalString(value: "wasForJarvis")
            case .notForJarvis: return OptionalString(value: "notForJarvis")
            case nil: return OptionalString(value: nil)
            }
        }
        rpc.on("addressee.analyze", .pure) { (p: AnalyzeParams) -> AnalysisDTO in
            let a = AddresseeDetector.analyze(p.text, knownNames: p.knownNames ?? [])
            return AnalysisDTO(lexical: a.lexical, vocative: a.vocative, otherAddressee: a.otherAddressee, strongOther: a.strongOther)
        }
        rpc.on("addressee.commandConfidence", .pure) { (p: TextParams) in DoubleResult(value: AddresseeDetector.commandConfidence(p.text)) }
        rpc.on("addressee.cueName", .pure) { (p: CueNameParams) in StringResult(value: AddresseeDetector.cueName(p.key, korean: p.korean)) }

        // Confirmations, music, YouTube ---------------------------------------------------------
        rpc.on("confirm.classify", .pure) { (p: TextParams) in OptionalBool(value: ConfirmationReply.classify(p.text)) }
        rpc.on("music.extract", .pure) { (p: TextParams) in OptionalString(value: MusicQuery.extract(from: p.text)) }
        rpc.on("youtube.parse", .pure) { (p: YouTubeParseParams) -> [VideoDTO] in
            YouTubeResults.parse(p.html, limit: p.limit ?? 10).map { VideoDTO(id: $0.id, title: $0.title) }
        }
        rpc.on("youtube.bestMatch", .pure) { (p: YouTubeBestParams) -> VideoDTO? in
            YouTubeResults.bestMatch(p.videos.map { YouTubeResults.Video(id: $0.id, title: $0.title) }, for: p.query)
                .map { VideoDTO(id: $0.id, title: $0.title) }
        }

        // Numbers, fuzzy matching ----------------------------------------------------------------
        rpc.on("numbers.firstNumber", .pure) { (p: TextParams) in OptionalDouble(value: NumberParsing.firstNumber(in: p.text)) }
        rpc.on("numbers.duration", .pure) { (p: TextParams) in OptionalDouble(value: NumberParsing.duration(in: p.text)) }
        rpc.on("numbers.percentage", .pure) { (p: TextParams) in OptionalDouble(value: NumberParsing.percentage(in: p.text)) }
        rpc.on("numbers.clockTime", .pure) { (p: TextParams) in OptionalClock(value: NumberParsing.clockTime(in: p.text).map { ClockDTO(hour: $0.hour, minute: $0.minute) }) }
        rpc.on("fuzzy.similarity", .pure) { (p: PairParams) in DoubleResult(value: FuzzyMatch.similarity(p.a, p.b)) }

        // Kyora keyboard (Hangul composition) ------------------------------------------------------
        rpc.on("keyboard.create") { [unowned self] (_: Empty) in self.store("kbd", Box(KeyboardTextEditor())) }
        rpc.on("keyboard.type") { [unowned self] (p: KeyboardParams) -> KeyboardResult in
            let e = try self.box(p.h, KeyboardTextEditor.self)
            var text = p.text
            if let k = p.key?.first { e.value.type(k, into: &text) }
            return KeyboardResult(text: text)
        }
        rpc.on("keyboard.insert") { [unowned self] (p: KeyboardParams) -> KeyboardResult in
            let e = try self.box(p.h, KeyboardTextEditor.self)
            var text = p.text
            e.value.insert(p.string ?? "", into: &text)
            return KeyboardResult(text: text)
        }
        rpc.on("keyboard.backspace") { [unowned self] (p: KeyboardParams) -> KeyboardResult in
            let e = try self.box(p.h, KeyboardTextEditor.self)
            var text = p.text
            e.value.backspace(&text)
            return KeyboardResult(text: text)
        }
        rpc.on("keyboard.end") { [unowned self] (p: FreeParams) -> Empty in
            try self.box(p.h, KeyboardTextEditor.self).value.endComposition()
            return Empty()
        }
        rpc.on("keyboard.rows", .pure) { (p: LayoutParams) -> RowsResult in
            let layout = KeyboardLayouts.Layout(rawValue: p.layout) ?? .korean
            return RowsResult(rows: KeyboardLayouts.rows(layout, shifted: p.shifted).map { $0.map(String.init) })
        }
    }
}
