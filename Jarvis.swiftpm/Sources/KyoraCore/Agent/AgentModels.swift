import Foundation

/// Purpose of an explanation text (requirement 2-(2)).
public enum ExplanationKind: String, Codable, CaseIterable {
    /// (2-1) Explanation of an error.
    case error
    /// (2-2) Explanation answering the user's question.
    case answer
    /// (2-3) How a task succeeded or failed, step by step.
    case process
    /// (2-4) How long a task is expected to take.
    case timeEstimate
}

public struct Explanation: Codable, Equatable {
    public var kind: ExplanationKind
    public var text: String

    public init(kind: ExplanationKind, text: String) {
        self.kind = kind
        self.text = text
    }
}

/// An option for continuous adjustment (requirement 2-(3)); tapping or saying it runs `utterance`.
public struct SuggestedOption: Codable, Equatable, Identifiable {
    public var id: String = UUID().uuidString
    public var label: String
    public var utterance: String

    public init(id: String = UUID().uuidString, label: String, utterance: String) {
        self.id = id
        self.label = label
        self.utterance = utterance
    }
}

/// A recommendation / proposal supporting the options (requirement 2-(4)).
public struct Recommendation: Codable, Equatable, Identifiable {
    public var id: String = UUID().uuidString
    public var text: String
    public var utterance: String?

    public init(id: String = UUID().uuidString, text: String, utterance: String? = nil) {
        self.id = id
        self.text = text
        self.utterance = utterance
    }
}

/// The complete, loggable result of one agent turn.
public struct AgentTurnResult: Codable, Equatable {
    public var reply: String
    public var language: DetectedLanguage
    public var explanations: [Explanation] = []
    public var options: [SuggestedOption] = []
    public var recommendations: [Recommendation] = []
    public var estimatedSeconds: Double?
    public var artifactPaths: [String] = []
    public var success: Bool = true

    public init(reply: String, language: DetectedLanguage, explanations: [Explanation] = [], options: [SuggestedOption] = [], recommendations: [Recommendation] = [], estimatedSeconds: Double? = nil, artifactPaths: [String] = [], success: Bool = true) {
        self.reply = reply
        self.language = language
        self.explanations = explanations
        self.options = options
        self.recommendations = recommendations
        self.estimatedSeconds = estimatedSeconds
        self.artifactPaths = artifactPaths
        self.success = success
    }
}

/// Where a command came from.
public enum InputModality: String, Codable {
    case voice, text, button, shortcut, system
}
