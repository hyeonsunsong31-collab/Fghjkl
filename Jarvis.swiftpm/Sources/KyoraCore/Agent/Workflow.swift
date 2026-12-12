import Foundation

public enum StepStatus: String, Codable {
    case pending, running, succeeded, failed, skipped
}

public enum WorkflowStatus: String, Codable {
    case planned, running, succeeded, failed, cancelled, interrupted
}

/// One step of an agent workflow.
public struct WorkflowStep: Codable, Identifiable, Equatable {
    public var id: String = UUID().uuidString
    public var title: String
    /// Deterministic command to run (fast path), if any.
    public var command: Command?
    /// Natural-language instruction for the language model (agentic path), if any.
    public var instruction: String?
    public var status: StepStatus = .pending
    public var resultSummary: String?
    public var error: String?
    public var startedAt: Date?
    public var finishedAt: Date?

    public var duration: TimeInterval? {
        guard let s = startedAt, let f = finishedAt else { return nil }
        return f.timeIntervalSince(s)
    }

    public init(id: String = UUID().uuidString, title: String, command: Command? = nil, instruction: String? = nil, status: StepStatus = .pending, resultSummary: String? = nil, error: String? = nil, startedAt: Date? = nil, finishedAt: Date? = nil) {
        self.id = id
        self.title = title
        self.command = command
        self.instruction = instruction
        self.status = status
        self.resultSummary = resultSummary
        self.error = error
        self.startedAt = startedAt
        self.finishedAt = finishedAt
    }
}

/// A multi-step task with resumable state. Every state change is checkpointed.
public struct Workflow: Codable, Identifiable, Equatable {
    public var id: String = UUID().uuidString
    public var title: String
    public var originalRequest: String
    public var language: DetectedLanguage
    public var createdAt: Date = Date()
    public var steps: [WorkflowStep]
    public var status: WorkflowStatus = .planned
    public var estimatedSeconds: Double?

    public var nextPendingIndex: Int? { steps.firstIndex { $0.status == .pending || $0.status == .running } }
    public var isFinished: Bool { [.succeeded, .failed, .cancelled].contains(status) }
    public var progress: Double {
        guard !steps.isEmpty else { return 1 }
        var done: Int = 0
        for step in steps where step.status == .succeeded || step.status == .skipped { done += 1 }
        return Double(done) / Double(steps.count)
    }

    public mutating func start(step i: Int, at date: Date = Date()) {
        guard steps.indices.contains(i) else { return }
        status = .running
        steps[i].status = .running
        steps[i].startedAt = date
    }

    public mutating func succeed(step i: Int, summary: String?, at date: Date = Date()) {
        guard steps.indices.contains(i) else { return }
        steps[i].status = .succeeded
        steps[i].resultSummary = summary
        steps[i].finishedAt = date
        if nextPendingIndex == nil { status = steps.contains { $0.status == .failed } ? .failed : .succeeded }
    }

    public mutating func fail(step i: Int, error: String, at date: Date = Date()) {
        guard steps.indices.contains(i) else { return }
        steps[i].status = .failed
        steps[i].error = error
        steps[i].finishedAt = date
        status = .failed
    }

    public mutating func cancel() {
        for i in steps.indices where steps[i].status == .pending || steps[i].status == .running {
            steps[i].status = .skipped
        }
        status = .cancelled
    }

    /// After an app restart, a step that was running is unknown → retry it.
    public mutating func markInterrupted() {
        guard !isFinished else { return }
        for i in steps.indices where steps[i].status == .running { steps[i].status = .pending }
        status = .interrupted
    }

    /// Human-readable process narration (requirement 2-(3)).
    public func narration(_ language: DetectedLanguage) -> String {
        var lines: [String] = []
        for (n, s) in steps.enumerated() {
            let mark: String
            switch s.status {
            case .succeeded: mark = "✓"
            case .failed: mark = "✗"
            case .running: mark = "…"
            case .skipped: mark = "–"
            case .pending: mark = "○"
            }
            var line = "\(mark) \(n + 1). \(s.title)"
            if let d = s.duration { line += language == .korean ? String(format: " (%.1f초)", d) : String(format: " (%.1fs)", d) }
            if let e = s.error { line += language == .korean ? " — 오류: \(e)" : " — error: \(e)" }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    public init(id: String = UUID().uuidString, title: String, originalRequest: String, language: DetectedLanguage, createdAt: Date = Date(), steps: [WorkflowStep], status: WorkflowStatus = .planned, estimatedSeconds: Double? = nil) {
        self.id = id
        self.title = title
        self.originalRequest = originalRequest
        self.language = language
        self.createdAt = createdAt
        self.steps = steps
        self.status = status
        self.estimatedSeconds = estimatedSeconds
    }
}

/// Snapshot persisted after every workflow state change (latest checkpoint wins).
public struct WorkflowCheckpoint: Codable, Equatable {
    public var workflow: Workflow
    public var savedAt: Date
    /// Opaque app state needed to resume (e.g. current 3D scene JSON).
    public var context: [String: String] = [:]

    public init(workflow: Workflow, savedAt: Date, context: [String: String] = [:]) {
        self.workflow = workflow
        self.savedAt = savedAt
        self.context = context
    }
}
