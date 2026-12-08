import Foundation

// The neural core: Brain (decisions, learning, memory, persistence), the output controller, and the
// 206-billion-neuron lattice loop (runs inside the host on its own queue, like the original's
// dedicated serial queue, and reports ticks only while the brain panel is visible).

struct ChannelDTO: Codable {
    var id: String
    var kind: ChannelKind
    var text: String
    var salience: Float?
    var recency: Float?
    var pinned: Bool?
}

struct GatedChannelDTO: Codable {
    var id: String
    var kind: ChannelKind
    var text: String
    var tokenCost: Int
    var salience: Float
    var recency: Float
    var pinned: Bool
    var gate: Float
}

struct BrainInputDTO: Codable {
    var text: String
    var language: DetectedLanguage
    var isVoice: Bool
    var grammarConfidence: Float
    var grammarIntent: IntentClass?
    var channels: [ChannelDTO]
    var body: BodyState
    var deepThinkAvailable: Bool
    var deepThinkRequested: Bool?
    var tokenBudget: Int?
}

struct BrainDecisionDTO: Codable {
    var id: String
    var action: AgentAction
    var actionProbabilities: [String: Float]
    var gatedChannels: [GatedChannelDTO]
    var intentScores: [String: Float]
    var topIntent: IntentClass
    var cerebellar: CerebellarOutput
    var salience: Float
    var urgency: Float
    var arousal: ArousalState
    var budget: ComputeBudget
    var novelty: Float
    /// Neuron ids as decimal strings (JavaScript numbers are exact only up to 2^53).
    var activeNeurons: [U64]
}

struct BrainOutcomeDTO: Codable {
    var success: Bool
    var actualSeconds: Double
    var feedback: FeedbackKind
    var controlViolations: Int
    var resolvedIntent: IntentClass?
    var outputCharacters: Int
}

/// One violation of the output-control constraints, in a JSON-friendly shape.
struct ViolationDTO: Codable {
    var kind: String
    var expected: DetectedLanguage?
    var found: DetectedLanguage?
    var text: String?
    var characters: Int?
    var limit: Int?
    /// Fixed locally by `repair` (address, markdown, length); the rest needs a regeneration.
    var repairableLocally: Bool?

    init(_ v: ControlViolation) {
        switch v {
        case .empty: kind = "empty"
        case .languageMismatch(let e, let f): kind = "languageMismatch"; expected = e; found = f
        case .informalRegister(let s): kind = "informalRegister"; text = s
        case .missingAddress: kind = "missingAddress"
        case .falseCompletionClaim(let s): kind = "falseCompletionClaim"; text = s
        case .tooLong(let c, let l): kind = "tooLong"; characters = c; limit = l
        case .markdownInSpeech: kind = "markdownInSpeech"
        }
        repairableLocally = v.isRepairableLocally
    }

    var core: ControlViolation? {
        switch kind {
        case "empty": return .empty
        case "languageMismatch": return .languageMismatch(expected: expected ?? .english, found: found ?? .english)
        case "informalRegister": return .informalRegister(text ?? "")
        case "missingAddress": return .missingAddress
        case "falseCompletionClaim": return .falseCompletionClaim(text ?? "")
        case "tooLong": return .tooLong(characters: characters ?? 0, limit: limit ?? 0)
        case "markdownInSpeech": return .markdownInSpeech
        default: return nil
        }
    }
}

/// The lattice loop: ticks the event-driven simulator at the configured rate.
final class LatticeLoop: @unchecked Sendable {
    struct Mode: Codable {
        /// Tick period. Original: 250 ms. Raised on AC power by the app.
        var periodMs: Int = 250
        var panelVisible: Bool = false
        /// Typing or speaking: the lattice waits (the screen and the voice come first).
        var paused: Bool = false
        /// Event caps (original: 60,000 with the brain panel showing, 4,000 otherwise).
        var panelCap: Int = 60_000
        var idleCap: Int = 4_000
        var synapsesPerSpike: Int = 48
        /// Adaptive panel cap: as many events as finish within this many ms per tick (0 = off).
        var adaptiveTargetMs: Double = 0
        var body: BodyState = BodyState()
    }

    struct TickDTO: Codable {
        var spikes: Int
        var synapticEvents: Int
        var activity: [String: Int]
        var sample: [UInt64]
        var events: Int
        var milliseconds: Double
    }

    let simulator: LatticeSimulator
    private let queue = DispatchQueue(label: "kyora.lattice")
    private let lock = NSLock()
    private var mode = Mode()
    private var running = true
    private var nsPerEvent: Double = 0
    private weak var rpc: KyoraRPC?
    private var thread: Thread?

    init(simulator: LatticeSimulator, rpc: KyoraRPC) {
        self.simulator = simulator
        self.rpc = rpc
        let t = Thread { [weak self] in self?.loop() }
        t.name = "kyora.lattice.clock"
        thread = t
        t.start()
    }

    func set(_ m: Mode) { lock.withLock { mode = m } }
    func current() -> Mode { lock.withLock { mode } }
    func stop() { lock.withLock { running = false } }

    func inject(_ ids: [NeuronID]) {
        let s = simulator
        queue.async { s.inject(ids) }
    }

    private func loop() {
        while lock.withLock({ running }) {
            let m = current()
            Thread.sleep(forTimeInterval: Double(max(20, m.periodMs)) / 1000)
            if m.paused { continue }
            let budget = Hypothalamus().budget(for: m.body)
            var cap = m.panelVisible ? m.panelCap : m.idleCap
            if m.panelVisible, m.adaptiveTargetMs > 0, nsPerEvent > 0 {
                cap = max(m.panelCap, Int(m.adaptiveTargetMs * 1_000_000 / nsPerEvent))
            }
            let events = min(budget.latticeEventsPerTick, cap)
            guard events > 0 else { continue }
            let s = simulator
            let started = DispatchTime.now().uptimeNanoseconds
            let stats: LatticeTickStats = queue.sync { s.step(eventBudget: events, synapsesPerSpike: m.synapsesPerSpike) }
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - started)
            if stats.synapticEvents > 1000 {
                let sample = elapsed / Double(stats.synapticEvents)
                nsPerEvent = nsPerEvent == 0 ? sample : nsPerEvent * 0.8 + sample * 0.2
            }
            if m.panelVisible {
                var activity: [String: Int] = [:]
                for (k, v) in stats.activity { activity[k.rawValue] = v }
                rpc?.notify("lattice.tick", TickDTO(spikes: stats.spikes, synapticEvents: stats.synapticEvents, activity: activity,
                                                    sample: stats.sample, events: events, milliseconds: elapsed / 1_000_000))
            }
        }
    }
}

extension HostState {
    struct BrainCreateParams: Codable { var seed: U64?; var directory: String? }
    struct BrainCreateResult: Codable { var h: String; var loaded: Bool; var error: String? }
    /// `stimulate` (default true): inject the decision's active neurons into the lattice, as the
    /// orchestrator does right after every decision.
    struct BrainProcessParams: Codable { var h: String; var input: BrainInputDTO; var stimulate: Bool? }
    struct BrainFeedbackParams: Codable { var h: String; var outcome: BrainOutcomeDTO }
    struct RewardResult: Codable { var reward: Float }
    struct SpeechRateParams: Codable { var h: String; var faster: Bool }
    struct SpeakingParams: Codable { var h: String; var speaking: Bool }
    struct RememberParams: Codable { var h: String; var text: String; var kind: String; var importance: Float }
    struct RecallParams: Codable { var h: String; var cue: String; var k: Int? }
    struct RecallItem: Codable { var episode: Episode; var score: Float }
    struct ConsolidateParams: Codable { var h: String; var replays: Int? }
    struct CountResult: Codable { var value: Int }
    struct DecayParams: Codable { var h: String; var factor: Float }
    struct DirParams: Codable { var h: String; var directory: String }
    struct BrainStats: Codable {
        var controlScore: Float
        var decisionsMade: Int
        var coreNeurons: Int
        var coreSynapses: Int
        var totalNeurons: U64
        var modulators: NeuromodulatorState
        var arousal: ArousalState
        var episodes: Int
    }
    struct QuestionParams: Codable { var text: String; var language: DetectedLanguage }
    struct BudgetParams: Codable { var body: BodyState }
    struct LatticeModeParams: Codable { var h: String; var mode: LatticeLoop.Mode }
    struct StimulateParams: Codable { var h: String; var ids: [U64] }
    struct CensusItem: Codable { var region: String; var neurons: U64 }

    struct VerifyParams: Codable {
        var text: String
        var expected: DetectedLanguage
        var toolsSucceeded: Bool
        var characterLimit: Int
        var forSpeech: Bool
    }
    struct RepairParams: Codable { var text: String; var violations: [ViolationDTO]; var language: DetectedLanguage }
    struct CorrectionParams: Codable { var violations: [ViolationDTO]; var language: DetectedLanguage }
    struct ClaimsResult: Codable { var english: [String]; var korean: [String] }

    final class BrainSlot: @unchecked Sendable {
        let brain: Brain
        let lattice: LatticeLoop
        init(brain: Brain, lattice: LatticeLoop) { self.brain = brain; self.lattice = lattice }
    }

    func registerNeuro() {
        rpc.on("brain.create") { [unowned self] (p: BrainCreateParams) -> BrainCreateResult in
            let brain = p.seed.map { Brain(seed: $0.value) } ?? Brain()
            var loaded = false
            var error: String?
            if let dir = p.directory {
                let url = URL(fileURLWithPath: dir, isDirectory: true)
                if FileManager.default.fileExists(atPath: url.appendingPathComponent("brain.bin").path) {
                    do { try brain.load(from: url); loaded = true } catch let e { error = String(describing: e) }
                }
            }
            let loop = LatticeLoop(simulator: LatticeSimulator(connectome: brain.connectome), rpc: self.rpc)
            self.lattice?.stop()
            self.lattice = loop
            let h = self.store("brain", BrainSlot(brain: brain, lattice: loop))
            return BrainCreateResult(h: h.h, loaded: loaded, error: error)
        }
        rpc.on("brain.process") { [unowned self] (p: BrainProcessParams) -> BrainDecisionDTO in
            let slot = try self.get(p.h, BrainSlot.self)
            let b = slot.brain
            let i = p.input
            let channels = i.channels.map {
                ContextChannel(id: $0.id, kind: $0.kind, text: $0.text, salience: $0.salience ?? 0.5,
                               recency: $0.recency ?? 0.5, pinned: $0.pinned ?? false, encoder: b.encoder)
            }
            var input = BrainInput(text: i.text, language: i.language, isVoice: i.isVoice, grammarConfidence: i.grammarConfidence,
                                   grammarIntent: i.grammarIntent, channels: channels, body: i.body,
                                   deepThinkAvailable: i.deepThinkAvailable)
            if let v = i.deepThinkRequested { input.deepThinkRequested = v }
            if let v = i.tokenBudget { input.tokenBudget = v }
            let d = b.process(input)
            if p.stimulate ?? true { slot.lattice.inject(d.activeNeurons) }
            var probs: [String: Float] = [:]
            for (k, v) in d.actionProbabilities { probs[k.rawValue] = v }
            var intents: [String: Float] = [:]
            for (k, v) in d.intentScores { intents[k.rawValue] = v }
            return BrainDecisionDTO(
                id: d.id.uuidString, action: d.action, actionProbabilities: probs,
                gatedChannels: d.gatedChannels.map {
                    GatedChannelDTO(id: $0.channel.id, kind: $0.channel.kind, text: $0.channel.text, tokenCost: $0.channel.tokenCost,
                                    salience: $0.channel.salience, recency: $0.channel.recency, pinned: $0.channel.pinned, gate: $0.gate)
                },
                intentScores: intents, topIntent: d.topIntent, cerebellar: d.cerebellar, salience: d.salience,
                urgency: d.urgency, arousal: d.arousal, budget: d.budget, novelty: d.novelty, activeNeurons: d.activeNeurons.map(U64.init))
        }
        rpc.on("brain.feedback") { [unowned self] (p: BrainFeedbackParams) -> RewardResult in
            let b = try self.get(p.h, BrainSlot.self).brain
            let o = p.outcome
            return RewardResult(reward: b.feedback(BrainOutcome(success: o.success, actualSeconds: o.actualSeconds, feedback: o.feedback,
                                                                controlViolations: o.controlViolations, resolvedIntent: o.resolvedIntent,
                                                                outputCharacters: o.outputCharacters)))
        }
        rpc.on("brain.adjustSpeechRate") { [unowned self] (p: SpeechRateParams) -> Empty in
            try self.get(p.h, BrainSlot.self).brain.adjustSpeechRate(faster: p.faster); return Empty()
        }
        rpc.on("brain.wake") { [unowned self] (p: FreeParams) -> Empty in try self.get(p.h, BrainSlot.self).brain.wake(); return Empty() }
        rpc.on("brain.sleep") { [unowned self] (p: FreeParams) -> Empty in try self.get(p.h, BrainSlot.self).brain.sleep(); return Empty() }
        rpc.on("brain.setSpeaking") { [unowned self] (p: SpeakingParams) -> Empty in
            try self.get(p.h, BrainSlot.self).brain.setSpeaking(p.speaking); return Empty()
        }
        rpc.on("brain.remember") { [unowned self] (p: RememberParams) -> Episode in
            try self.get(p.h, BrainSlot.self).brain.remember(p.text, kind: p.kind, importance: p.importance)
        }
        rpc.on("brain.recall") { [unowned self] (p: RecallParams) -> [RecallItem] in
            try self.get(p.h, BrainSlot.self).brain.recall(p.cue, k: p.k ?? 5).map { RecallItem(episode: $0.0, score: $0.1) }
        }
        rpc.on("brain.consolidate") { [unowned self] (p: ConsolidateParams) -> CountResult in
            CountResult(value: try self.get(p.h, BrainSlot.self).brain.consolidate(replays: p.replays ?? 16))
        }
        rpc.on("brain.decay") { [unowned self] (p: DecayParams) -> Empty in
            try self.get(p.h, BrainSlot.self).brain.connectome.plasticity.decay(factor: p.factor); return Empty()
        }
        rpc.on("brain.save") { [unowned self] (p: DirParams) -> Empty in
            try self.get(p.h, BrainSlot.self).brain.save(to: URL(fileURLWithPath: p.directory, isDirectory: true)); return Empty()
        }
        rpc.on("brain.load") { [unowned self] (p: DirParams) -> Empty in
            try self.get(p.h, BrainSlot.self).brain.load(from: URL(fileURLWithPath: p.directory, isDirectory: true)); return Empty()
        }
        rpc.on("brain.stats") { [unowned self] (p: FreeParams) -> BrainStats in
            let b = try self.get(p.h, BrainSlot.self).brain
            return BrainStats(controlScore: b.controlScore, decisionsMade: b.decisionsMade, coreNeurons: b.coreNeuronCount,
                              coreSynapses: b.coreSynapseCount, totalNeurons: U64(Lattice3D.totalNeurons), modulators: b.modulators,
                              arousal: b.brainstem.arousal, episodes: b.hippocampus.episodes.count)
        }
        rpc.on("brain.looksLikeQuestion", .pure) { (p: QuestionParams) in BoolResult(value: Brain.looksLikeQuestion(p.text, language: p.language)) }
        rpc.on("brain.budget", .pure) { (p: BudgetParams) in Hypothalamus().budget(for: p.body) }

        // Lattice ----------------------------------------------------------------------------------
        rpc.on("lattice.setMode") { [unowned self] (p: LatticeModeParams) -> Empty in
            try self.get(p.h, BrainSlot.self).lattice.set(p.mode); return Empty()
        }
        rpc.on("lattice.stimulate") { [unowned self] (p: StimulateParams) -> Empty in
            try self.get(p.h, BrainSlot.self).lattice.inject(p.ids.map(\.value)); return Empty()
        }
        rpc.on("lattice.census", .pure) { (_: Empty) -> [CensusItem] in
            Lattice3D.census().map { CensusItem(region: String(describing: $0.key), neurons: U64($0.value)) }.sorted { $0.region < $1.region }
        }

        // Output controller --------------------------------------------------------------------------
        rpc.on("output.verify", .pure) { (p: VerifyParams) -> [ViolationDTO] in
            OutputController().verify(p.text, expected: p.expected, toolsSucceeded: p.toolsSucceeded,
                                      characterLimit: p.characterLimit, forSpeech: p.forSpeech).map(ViolationDTO.init)
        }
        rpc.on("output.repair", .pure) { (p: RepairParams) -> StringResult in
            StringResult(value: OutputController().repair(p.text, violations: p.violations.compactMap(\.core), language: p.language))
        }
        rpc.on("output.correctionInstruction", .pure) { (p: CorrectionParams) -> StringResult in
            StringResult(value: OutputController().correctionInstruction(for: p.violations.compactMap(\.core), language: p.language))
        }
        rpc.on("output.claims", .pure) { (_: Empty) in
            ClaimsResult(english: OutputController.englishCompletionClaims, korean: OutputController.koreanCompletionClaims)
        }
    }
}
