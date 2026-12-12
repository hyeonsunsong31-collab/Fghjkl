import KyoraCore
import Foundation
import FoundationModels
import JavaScriptCore
import Observation
import os

/// Kyora's vibe-coding stats, measured on this device: the on-device model writes every
/// benchmark function itself, repairs it from the public examples only, and the hidden tests
/// score it in JavaScriptCore. Nothing is estimated, borrowed or written in by hand, and no
/// cloud model is run, so no comparison with one is shown.
@MainActor
final class CodingStats {
    static let shared = CodingStats()

    private(set) var history: [CodingBench.Run] {
        get { access(keyPath: \.history); return _history }
        set { withMutation(keyPath: \.history) { _history = newValue } }
    }
    private var _history: [CodingBench.Run] = []
    private(set) var running: Bool {
        get { access(keyPath: \.running); return _running }
        set { withMutation(keyPath: \.running) { _running = newValue } }
    }
    private var _running: Bool = false
    private(set) var done: Int {
        get { access(keyPath: \.done); return _done }
        set { withMutation(keyPath: \.done) { _done = newValue } }
    }
    private var _done: Int = 0
    private(set) var current: String {
        get { access(keyPath: \.current); return _current }
        set { withMutation(keyPath: \.current) { _current = newValue } }
    }
    private var _current: String = ""
    private(set) var message: String {
        get { access(keyPath: \.message); return _message }
        set { withMutation(keyPath: \.message) { _message = newValue } }
    }
    private var _message: String = ""
    private var job: Task<Void, Never>?

    var last: CodingBench.Run? { history.last }

    private static var file: URL {
        let dir: URL = JarvisPaths.root.appendingPathComponent("Stats", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("coding-bench.json")
    }

    init() {
        if let data = try? Data(contentsOf: Self.file) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            history = (try? decoder.decode([CodingBench.Run].self, from: data)) ?? []
        }
    }

    /// The model the benchmark runs on: Apple Intelligence when available, else Deep-Think.
    static func engine(deepThink: DeepThinkEngine) -> String? {
        if case .available = SystemLanguageModel.default.availability { return "Apple Intelligence (on-device)" }
        if deepThink.isAvailable { return "Deep-Think Qwen3 (on-device)" }
        return nil
    }

    /// Measure once by itself when there is no complete result yet (no tap needed).
    func measureIfNeeded(deepThink: DeepThinkEngine, korean: Bool) {
        guard !running, last?.complete != true, Self.engine(deepThink: deepThink) != nil else { return }
        measure(deepThink: deepThink, korean: korean)
    }

    func measure(deepThink: DeepThinkEngine, korean: Bool) {
        guard !running else { return }
        guard let engine = Self.engine(deepThink: deepThink) else {
            message = korean ? "기기 안 언어 모델이 없어 측정할 수 없습니다 (Apple Intelligence를 켜거나 심층 사고 모델을 받아 주십시오)."
                             : "No on-device language model to measure (turn on Apple Intelligence or download the Deep-Think model)."
            return
        }
        // Never record a score from a broken scorer.
        guard CodingBench.scorerWorks(evaluate: BenchModel.evaluate) else {
            message = korean ? "채점기 자체 점검에 실패해 측정하지 않았습니다." : "The scorer failed its own check, so nothing was measured."
            Log.agent.error("Coding stats: scorer self-check failed")
            return
        }
        running = true
        done = 0
        message = ""
        let useApple: Bool = engine.hasPrefix("Apple")
        job = Task { [weak self] in
            var results: [CodingBench.TaskResult] = []
            for task in CodingBench.tasks {
                if Task.isCancelled { break }
                self?.current = task.id
                let result: CodingBench.TaskResult = await CodingBench.solve(task, ask: { (prompt: String, temperature: Double) async -> String? in
                    if useApple { return await BenchModel.askApple(prompt, temperature: temperature) }
                    return await BenchModel.askDeepThink(prompt, temperature: temperature, engine: deepThink)
                }, evaluate: BenchModel.evaluate)
                results.append(result)
                self?.done = results.count
                Log.agent.info("Coding stats: \(task.id, privacy: .public) \(result.passed ? "pass" : "fail", privacy: .public) (\(result.testsPassed)/\(result.testsTotal))")
            }
            self?.finish(CodingBench.Run(version: CodingBench.version, engine: engine, date: Date(), results: results), korean: korean)
        }
    }

    func cancel() { job?.cancel() }

    private func finish(_ run: CodingBench.Run, korean: Bool) {
        running = false
        current = ""
        guard run.complete else {
            message = korean ? "측정을 멈췄습니다 (완료된 측정만 기록합니다)." : "Stopped (only complete measurements are kept)."
            return
        }
        history.append(run)
        if history.count > 12 { history.removeFirst(history.count - 12) }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(history) { try? data.write(to: Self.file, options: .atomic) }
        Log.agent.info("Coding stats: \(run.passed)/\(run.total) passed on \(run.engine, privacy: .public)")
    }

    // MARK: Observation (written out instead of the @Observable macro, which made the
    // compiler expand every property: too slow for Swift Playground on the iPad)
    private let _observationRegistrar = ObservationRegistrar()
    nonisolated func access<Member>(keyPath: KeyPath<CodingStats, Member>) {
        _observationRegistrar.access(self, keyPath: keyPath)
    }
    nonisolated func withMutation<Member, MutationResult>(keyPath: KeyPath<CodingStats, Member>, _ mutation: () throws -> MutationResult) rethrows -> MutationResult {
        try _observationRegistrar.withMutation(of: self, keyPath: keyPath, mutation)
    }
}

extension CodingStats: Observation.Observable {}

/// The model calls and the JavaScript engine, off the main actor.
enum BenchModel {
    static func askApple(_ prompt: String, temperature: Double) async -> String? {
        let session = LanguageModelSession(instructions: CodingBench.instructions)
        do {
            return try await session.respond(to: prompt, options: GenerationOptions(temperature: temperature, maximumResponseTokens: 1200)).content
        } catch {
            Log.agent.error("Coding stats: model error \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    @MainActor
    static func askDeepThink(_ prompt: String, temperature: Double, engine: DeepThinkEngine) async -> String? {
        let request = LLMRequest(userText: CodingBench.instructions + "\n\n" + prompt, language: .english, context: [], withTools: false,
                                 temperature: Float(temperature), maxTokens: 1200, verbosity: 1, correction: nil)
        return try? await engine.respond(request, onText: { _ in }).reply
    }

    /// Runs one test program in a fresh JavaScriptCore context; the program evaluates to a JSON
    /// report string (its loops are guarded, so it always ends).
    static func evaluate(_ program: String) -> String? {
        guard let context = JSContext() else { return nil }
        context.exceptionHandler = { _, _ in }
        guard let value = context.evaluateScript(program), value.isString else { return nil }
        return value.toString()
    }
}
