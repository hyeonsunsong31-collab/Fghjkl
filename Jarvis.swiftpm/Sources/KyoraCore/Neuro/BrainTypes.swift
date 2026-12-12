import Foundation

/// Coarse intent classes learned by the cortex (L5 readout).
public enum IntentClass: String, CaseIterable, Codable {
    case smallTalk, question, command3D, deviceControl, appLaunch, music, web, fileTask, memoryRecall, systemControl, creative, other

    public var index: Int { Self.allCases.firstIndex(of: self)! }
}

/// High-level action chosen by the basal ganglia.
public enum AgentAction: String, CaseIterable, Codable {
    /// Deterministic grammar command — instant, no language model.
    case fastCommand
    /// Conversational answer from the language model.
    case conversational
    /// Language model with tool calling (agentic).
    case toolUse
    /// Ask the user a clarifying question.
    case clarify
    /// Escalate to the larger local "deep think" model.
    case deepThink

    public var index: Int { Self.allCases.firstIndex(of: self)! }
}

/// Kinds of context the thalamus can relay to the language model.
public enum ChannelKind: String, CaseIterable, Codable {
    case conversation, memory, scene, device, toolResult, screen, profile, task

    public var index: Int { Self.allCases.firstIndex(of: self)! }
}

/// A candidate piece of context competing for the language model's limited window.
public struct ContextChannel: Codable, Equatable {
    public var id: String
    public var kind: ChannelKind
    public var text: String
    public var tokenCost: Int
    /// 0…1, externally estimated importance.
    public var salience: Float
    /// 0…1, 1 = just now.
    public var recency: Float
    /// Always include if it fits.
    public var pinned: Bool = false
    public var code: SparseCode

    public init(id: String, kind: ChannelKind, text: String, salience: Float = 0.5, recency: Float = 0.5, pinned: Bool = false, encoder: TextEncoder = TextEncoder()) {
        self.id = id
        self.kind = kind
        self.text = text
        // Rough token estimate: Hangul packs far fewer characters per token than Latin text.
        self.tokenCost = max(1, Hangul.hangulRatio(text) > 0.3 ? text.count * 2 / 3 : text.count / 3)
        self.salience = salience
        self.recency = recency
        self.pinned = pinned
        self.code = encoder.encode(text)
    }
}

public struct GatedChannel: Equatable {
    public var channel: ContextChannel
    public var gate: Float

    public init(channel: ContextChannel, gate: Float) {
        self.channel = channel
        self.gate = gate
    }
}

/// Homeostatic inputs from the device "body".
public struct BodyState: Codable, Equatable {
    public var batteryLevel: Float = 1
    public var isCharging: Bool = false
    /// 0 nominal, 1 fair, 2 serious, 3 critical.
    public var thermalState: Int = 0
    public var lowPowerMode: Bool = false

    public init(batteryLevel: Float = 1, isCharging: Bool = false, thermalState: Int = 0, lowPowerMode: Bool = false) {
        self.batteryLevel = batteryLevel
        self.isCharging = isCharging
        self.thermalState = thermalState
        self.lowPowerMode = lowPowerMode
    }
}

/// Compute budget decided by the hypothalamus.
public struct ComputeBudget: Codable, Equatable {
    public var allowDeepThink: Bool
    public var latticeEventsPerTick: Int
    public var allowConsolidation: Bool
    public var maxResponseTokens: Int

    public init(allowDeepThink: Bool, latticeEventsPerTick: Int, allowConsolidation: Bool, maxResponseTokens: Int) {
        self.allowDeepThink = allowDeepThink
        self.latticeEventsPerTick = latticeEventsPerTick
        self.allowConsolidation = allowConsolidation
        self.maxResponseTokens = maxResponseTokens
    }
}

public enum ArousalState: String, Codable {
    case asleep, listening, attentive, speaking
}

public enum FeedbackKind: String, Codable {
    case positive, negative, interrupted, correction, neutral, requestedMoreDetail, requestedBrevity
}

/// What the brain receives for each user turn.
public struct BrainInput {
    public var text: String
    public var language: DetectedLanguage
    public var isVoice: Bool
    /// Confidence of the deterministic command grammar (0 if no match).
    public var grammarConfidence: Float
    /// Intent class implied by the grammar match, used as a teaching label for the cortex.
    public var grammarIntent: IntentClass?
    public var channels: [ContextChannel]
    public var body: BodyState
    public var deepThinkAvailable: Bool
    public var deepThinkRequested: Bool = false
    public var tokenBudget: Int = 900

    public init(text: String, language: DetectedLanguage, isVoice: Bool, grammarConfidence: Float, grammarIntent: IntentClass? = nil, channels: [ContextChannel], body: BodyState, deepThinkAvailable: Bool, deepThinkRequested: Bool = false, tokenBudget: Int = 900) {
        self.text = text
        self.language = language
        self.isVoice = isVoice
        self.grammarConfidence = grammarConfidence
        self.grammarIntent = grammarIntent
        self.channels = channels
        self.body = body
        self.deepThinkAvailable = deepThinkAvailable
        self.deepThinkRequested = deepThinkRequested
        self.tokenBudget = tokenBudget
    }
}

/// The brain's control decision for one turn.
public struct BrainDecision {
    public var id: UUID = UUID()
    public var action: AgentAction
    public var actionProbabilities: [AgentAction: Float]
    public var gatedChannels: [GatedChannel]
    public var intentScores: [IntentClass: Float]
    public var topIntent: IntentClass
    public var cerebellar: CerebellarOutput
    public var salience: Float
    public var urgency: Float
    public var arousal: ArousalState
    public var budget: ComputeBudget
    public var novelty: Float
    /// Lattice IDs of core neurons active during this decision (for the brain hologram).
    public var activeNeurons: [NeuronID]

    public init(id: UUID = UUID(), action: AgentAction, actionProbabilities: [AgentAction: Float], gatedChannels: [GatedChannel], intentScores: [IntentClass: Float], topIntent: IntentClass, cerebellar: CerebellarOutput, salience: Float, urgency: Float, arousal: ArousalState, budget: ComputeBudget, novelty: Float, activeNeurons: [NeuronID]) {
        self.id = id
        self.action = action
        self.actionProbabilities = actionProbabilities
        self.gatedChannels = gatedChannels
        self.intentScores = intentScores
        self.topIntent = topIntent
        self.cerebellar = cerebellar
        self.salience = salience
        self.urgency = urgency
        self.arousal = arousal
        self.budget = budget
        self.novelty = novelty
        self.activeNeurons = activeNeurons
    }
}

/// What happened after a decision, for learning.
public struct BrainOutcome {
    public var success: Bool
    public var actualSeconds: Double
    public var feedback: FeedbackKind
    /// Number of output-control violations detected before repair.
    public var controlViolations: Int
    /// Ground-truth intent if it became known (e.g. grammar or tool executed).
    public var resolvedIntent: IntentClass?
    public var outputCharacters: Int

    public init(success: Bool, actualSeconds: Double, feedback: FeedbackKind, controlViolations: Int, resolvedIntent: IntentClass? = nil, outputCharacters: Int) {
        self.success = success
        self.actualSeconds = actualSeconds
        self.feedback = feedback
        self.controlViolations = controlViolations
        self.resolvedIntent = resolvedIntent
        self.outputCharacters = outputCharacters
    }
}
