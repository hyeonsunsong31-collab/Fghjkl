import Foundation

/// **Amygdala** — salience, urgency and valence of an input.
public struct Amygdala {
    public struct Appraisal: Equatable {
        public var salience: Float
        public var urgency: Float
        /// −1 negative … +1 positive.
        public var valence: Float

        public init(salience: Float, urgency: Float, valence: Float) {
            self.salience = salience
            self.urgency = urgency
            self.valence = valence
        }
    }

    public static let urgentWords = ["urgent", "emergency", "asap", "immediately", "now", "quick", "hurry", "help",
                              "긴급", "급해", "빨리", "당장", "지금", "어서", "도와", "응급", "위험"]
    public static let negativeWords = ["wrong", "no", "bad", "stop", "terrible", "annoying", "useless", "hate",
                                "틀렸", "아니", "별로", "싫", "그만", "짜증", "답답", "실망"]
    public static let positiveWords = ["thanks", "thank you", "great", "perfect", "good", "excellent", "brilliant", "love",
                                "고마", "감사", "좋아", "완벽", "훌륭", "최고", "잘했"]

    /// English cues match whole words/phrases; Korean cues match stems inside words.
    public static func hits(_ cues: [String], in lower: String, tokens: Set<String>) -> Int {
        // A loop and a function, not a multi-statement closure: Swift Playground type-checks a
        // closure's whole body as one expression under a small memory limit.
        let padded: String = " " + lower + " "
        var count: Int = 0
        for cue in cues where matches(cue, lower: lower, padded: padded, tokens: tokens) {
            count += 1
        }
        return count
    }

    private static func matches(_ cue: String, lower: String, padded: String, tokens: Set<String>) -> Bool {
        let ascii: Bool = cue.unicodeScalars.allSatisfy { (u: Unicode.Scalar) -> Bool in u.isASCII }
        guard ascii else { return lower.contains(cue) }
        if cue.contains(" ") {
            let phrase: String = " " + cue + " "
            return padded.contains(phrase)
        }
        return tokens.contains(cue)
    }

    public func appraise(_ text: String) -> Appraisal {
        let lower = text.lowercased()
        let tokens = Set(TextEncoder.tokens(lower))
        let urgentHits = Self.hits(Self.urgentWords, in: lower, tokens: tokens)
        let neg = Self.hits(Self.negativeWords, in: lower, tokens: tokens)
        let pos = Self.hits(Self.positiveWords, in: lower, tokens: tokens)
        let marks: Int = text.filter { (c: Character) -> Bool in c == "!" }.count
        let exclaim: Float = Float(marks)
        let letters: String = text.filter { (c: Character) -> Bool in c.isLetter }
        let upper: Int = letters.filter { (c: Character) -> Bool in c.isUppercase }.count
        let caps: Float = letters.isEmpty ? 0 : Float(upper) / Float(letters.count)
        let shouting: Float = (caps > 0.6 && letters.count > 3) ? 0.3 : 0
        let urgencyRaw: Float = Float(urgentHits) * 0.35 + exclaim * 0.1 + shouting
        let urgency: Float = NeuroMath.clamp(urgencyRaw, 0, 1)
        let valence: Float = NeuroMath.clamp(Float(pos - neg) * 0.4, -1, 1)
        let salienceRaw: Float = 0.3 + urgency * 0.5 + abs(valence) * 0.3
        let salience: Float = NeuroMath.clamp(salienceRaw, 0, 1)
        return Appraisal(salience: salience, urgency: urgency, valence: valence)
    }

    public init() {}
}

/// **Hypothalamus** — homeostasis: keeps the AI's appetite for compute within
/// what the battery and temperature of the device can afford.
public struct Hypothalamus {
    public func budget(for body: BodyState) -> ComputeBudget {
        let hot = body.thermalState >= 2
        let critical = body.thermalState >= 3
        let lowBattery = body.batteryLevel < 0.15 && !body.isCharging
        let allowDeep = !critical && !lowBattery && !(body.lowPowerMode && !body.isCharging)
        var events = 2_000_000
        if body.lowPowerMode || hot { events = 250_000 }
        if critical || lowBattery { events = 0 }
        if body.isCharging && !hot { events = 4_000_000 }
        return ComputeBudget(allowDeepThink: allowDeep,
                             latticeEventsPerTick: events,
                             allowConsolidation: body.isCharging || body.batteryLevel > 0.5,
                             maxResponseTokens: (body.lowPowerMode || hot) ? 400 : 900)
    }

    public init() {}
}

/// **Brainstem** — arousal (reticular activating system), neuromodulator nuclei
/// (VTA dopamine, locus-coeruleus noradrenaline, raphe serotonin, basal-forebrain
/// acetylcholine) and the inferior olive that turns prediction errors into
/// climbing-fibre teaching signals.
public final class Brainstem {
    public private(set) var arousal: ArousalState = .asleep
    public var modulators = NeuromodulatorState()

    public func transition(to state: ArousalState) {
        arousal = state
        switch state {
        case .asleep:
            modulators.acetylcholine = 0.2
            modulators.noradrenaline = 0.1
        case .listening:
            modulators.acetylcholine = 0.5
            modulators.noradrenaline = 0.3
        case .attentive:
            modulators.acetylcholine = 0.8
            modulators.noradrenaline = 0.45
        case .speaking:
            modulators.acetylcholine = 0.6
        }
    }

    /// Phasic responses to an appraised input.
    public func respond(to appraisal: Amygdala.Appraisal, novelty: Float) {
        modulators.noradrenaline += 0.3 * appraisal.urgency + 0.15 * novelty
        modulators.acetylcholine += 0.2 * appraisal.salience
        modulators.serotonin += 0.1 * appraisal.valence
        modulators.clampAll()
    }

    /// VTA: broadcast the reward-prediction error.
    public func releaseDopamine(_ rpe: Float) {
        modulators.dopamine = NeuroMath.clamp(rpe, -1, 1)
        if rpe > 0 { modulators.serotonin += 0.05 * rpe }
        modulators.clampAll()
    }

    /// Inferior olive: prediction error → climbing-fibre error (clipped).
    public func climbingFibre(predicted: Float, actual: Float) -> Float {
        NeuroMath.clamp(predicted - actual, -1, 1)
    }

    public func relax() { modulators.relax() }

    public init() {}
}
