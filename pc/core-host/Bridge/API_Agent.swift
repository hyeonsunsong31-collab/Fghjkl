import Foundation

// Agent core: persona instructions and phrasing, options/recommendations, time estimates, workflows.

extension HostState {
    struct InstructionsParams: Codable { var language: DetectedLanguage; var deviceName: String? }
    struct ConfirmationParams: Codable { var command: Command; var language: DetectedLanguage; var detail: String?; var variant: Int? }
    struct VariantParams: Codable { var language: DetectedLanguage; var variant: Int? }
    struct QuestionForParams: Codable { var command: Command; var language: DetectedLanguage }
    struct AcknowledgeParams: Codable { var change: String; var language: DetectedLanguage; var variant: Int? }
    struct ShapeNameParams: Codable { var shape: String; var language: DetectedLanguage; var count: Int? }
    struct ColorNameParams: Codable { var color: String; var language: DetectedLanguage }
    struct OptionsParams: Codable { var command: Command; var language: DetectedLanguage; var success: Bool }
    struct OptionsResult: Codable { var options: [SuggestedOption]; var recommendations: [Recommendation] }
    struct TimeCreateParams: Codable { var state: TimeEstimator? }
    struct TimeRecordParams: Codable { var h: String; var key: String; var seconds: Double }
    struct TimeEstimateParams: Codable { var h: String; var key: String; var cerebellar: Double? }
    struct TimeAnnounceParams: Codable { var h: String; var seconds: Double }
    struct TimePhraseParams: Codable { var seconds: Double; var language: DetectedLanguage }
    struct NarrationParams: Codable { var workflow: Workflow; var language: DetectedLanguage }
    struct WorkflowOpParams: Codable {
        var workflow: Workflow
        /// start | succeed | fail | cancel | interrupt
        var op: String
        var step: Int?
        var summary: String?
        var error: String?
    }
    struct WorkflowInfo: Codable { var workflow: Workflow; var nextPendingIndex: Int?; var isFinished: Bool; var progress: Double }

    func registerAgent() {
        rpc.on("persona.instructions", .pure) { (p: InstructionsParams) in
            StringResult(value: Persona.instructions(p.language, deviceName: p.deviceName ?? "iPad"))
        }
        rpc.on("persona.confirmation", .pure) { (p: ConfirmationParams) in
            StringResult(value: Persona.confirmation(for: p.command, language: p.language, detail: p.detail, variant: p.variant ?? 0))
        }
        rpc.on("persona.failurePreamble", .pure) { (p: VariantParams) in
            StringResult(value: Persona.failurePreamble(p.language, variant: p.variant ?? 0))
        }
        rpc.on("persona.confirmationQuestion", .pure) { (p: QuestionForParams) in
            StringResult(value: Persona.confirmationQuestion(for: p.command, language: p.language))
        }
        rpc.on("persona.acknowledgeSuggestion", .pure) { (p: AcknowledgeParams) in
            StringResult(value: Persona.acknowledgeSuggestion(p.change, language: p.language, variant: p.variant ?? 0))
        }
        rpc.on("persona.shapeName", .pure) { (p: ShapeNameParams) in
            StringResult(value: Persona.shapeName(p.shape, p.language, count: p.count ?? 1))
        }
        rpc.on("persona.colorName", .pure) { (p: ColorNameParams) in StringResult(value: Persona.colorName(p.color, p.language)) }

        rpc.on("options.generate", .pure) { (p: OptionsParams) -> OptionsResult in
            let (o, r) = OptionGenerator().options(after: p.command, language: p.language, success: p.success)
            return OptionsResult(options: o, recommendations: r)
        }

        rpc.on("time.create") { [unowned self] (p: TimeCreateParams) in self.store("time", Box(p.state ?? TimeEstimator())) }
        rpc.on("time.record") { [unowned self] (p: TimeRecordParams) -> TimeEstimator in
            let t = try self.box(p.h, TimeEstimator.self)
            t.value.record(key: p.key, seconds: p.seconds)
            return t.value
        }
        rpc.on("time.estimate") { [unowned self] (p: TimeEstimateParams) in
            DoubleResult(value: try self.box(p.h, TimeEstimator.self).value.estimate(key: p.key, cerebellar: p.cerebellar))
        }
        rpc.on("time.shouldAnnounce") { [unowned self] (p: TimeAnnounceParams) in
            BoolResult(value: try self.box(p.h, TimeEstimator.self).value.shouldAnnounce(p.seconds))
        }
        rpc.on("time.state") { [unowned self] (p: FreeParams) in try self.box(p.h, TimeEstimator.self).value }
        rpc.on("time.phrase", .pure) { (p: TimePhraseParams) in StringResult(value: TimeEstimator.phrase(p.seconds, language: p.language)) }

        rpc.on("workflow.narration", .pure) { (p: NarrationParams) in StringResult(value: p.workflow.narration(p.language)) }
        rpc.on("workflow.apply", .pure) { (p: WorkflowOpParams) -> WorkflowInfo in
            var w = p.workflow
            let i = p.step ?? 0
            switch p.op {
            case "start": w.start(step: i)
            case "succeed": w.succeed(step: i, summary: p.summary)
            case "fail": w.fail(step: i, error: p.error ?? "")
            case "cancel": w.cancel()
            case "interrupt": w.markInterrupted()
            case "info": break
            default: throw RPCError.invalid("unknown workflow op \(p.op)")
            }
            return WorkflowInfo(workflow: w, nextPendingIndex: w.nextPendingIndex, isFinished: w.isFinished, progress: w.progress)
        }
        rpc.on("workflow.new", .pure) { (p: WorkflowNewParams) -> WorkflowInfo in
            let w = Workflow(title: p.title, originalRequest: p.originalRequest, language: p.language,
                             steps: p.steps.map { WorkflowStep(title: $0.title, command: $0.command) })
            return WorkflowInfo(workflow: w, nextPendingIndex: w.nextPendingIndex, isFinished: w.isFinished, progress: w.progress)
        }
    }

    struct WorkflowNewParams: Codable {
        struct Step: Codable { var title: String; var command: Command? }
        var title: String
        var originalRequest: String
        var language: DetectedLanguage
        var steps: [Step]
    }
}
