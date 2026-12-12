import KyoraCore
import Foundation
import os

/// Runs one conversational turn end to end:
///
/// input → language detection → command grammar → **brain decision**
/// (thalamic context gating, basal-ganglia action selection, cerebellar
/// control parameters, time prediction) → fast command execution or language
/// model with tools (streamed to speech) → **output control** (verify / repair /
/// regenerate) → logging of every artefact → learning feedback to the brain.
@MainActor
final class Orchestrator {
    unowned let c: JarvisController
    private let grammar = CommandGrammar()
    private let outputControl = OutputController()
    private let optionGenerator = OptionGenerator()
    private var turnCounter = 0

    /// Bookkeeping of the previous turn, judged when the next input arrives.
    private struct PendingFeedback {
        var success: Bool
        var seconds: Double
        var violations: Int
        var intent: IntentClass?
        var characters: Int
        var interrupted: Bool
    }
    private var pending: PendingFeedback?

    init(controller: JarvisController) { c = controller }

    func noteInterruption() { pending?.interrupted = true }

    // MARK: Turn

    /// `alreadyShown`: the request is already in the chat (shown the moment it was submitted).
    /// `attachments`: files sent with the message.
    func handle(_ raw: String, modality: InputModality, languageHint: DetectedLanguage?, confidence: Double?, alreadyShown: Bool = false,
                attachments: [ChatAttachment] = []) async {
        // One function per phase: a single long async function made the compiler copy its whole
        // state at every suspension point (too much code for Swift Playground's whole-app compile).
        guard let turn = begin(raw, languageHint: languageHint, modality: modality) else { return }
        if await answeredConfirmation(turn, alreadyShown: alreadyShown) { return }
        let commandID: String = logRequest(turn, raw: raw, modality: modality, confidence: confidence, alreadyShown: alreadyShown)
        var files: [ChatAttachment] = []
        if !attachments.isEmpty {
            guard let read = await readAttachments(attachments, turn: turn) else { return }
            files = read
        }
        defer { c.rememberAttachments(files) }
        guard let plan = makePlan(turn, files: files, commandID: commandID, modality: modality) else { return }
        let outcome: (result: AgentTurnResult, violations: Int) = await run(plan, turn: turn)
        complete(plan, turn: turn, result: outcome.result, violations: outcome.violations)
    }

    /// The request after any wake phrase, in the language Kyora answers in.
    private struct Turn {
        let text: String
        let language: DetectedLanguage
        let started: Date
    }

    /// What the turn will do, decided before anything waits.
    private struct Plan {
        let parsed: GrammarResult
        let decision: BrainDecision
        let useFast: Bool
        let routeKey: String
        let estimate: Double
        let runID: String
        let explanations: [Explanation]
    }

    /// Wake phrase, language and feedback on the previous turn; nil when there is nothing more to do.
    private func begin(_ raw: String, languageHint: DetectedLanguage?, modality: InputModality) -> Turn? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        turnCounter += 1
        let started = Date()

        // Typed or spoken wake phrase with a trailing command.
        if let wake = WakeWordMatcher().match(text) {
            if wake.trailingCommand.isEmpty {
                // An explicit wake phrase is always answered with the wake response.
                c.respondToWake()
                return nil
            }
            if !c.isAwake { c.wake(source: modality) }
            text = wake.trailingCommand
        }

        // Language: follow the user's language automatically (or the fixed mode).
        let detected = languageHint ?? c.detectLanguage(text)
        let language: DetectedLanguage
        switch c.languageMode {
        case .auto: language = detected
        case .korean: language = .korean
        case .english: language = .english
        }
        c.currentLanguage = language
        c.speechInput.noteLanguage(language)

        // Judge the previous turn from this reaction, then teach the brain.
        deliverPendingFeedback(reaction: text)
        return Turn(text: text, language: language, started: started)
    }

    /// Pending confirmation (calls, messages, clearing the scene): yes / no by voice, text or button.
    /// True when this input was that answer.
    private func answeredConfirmation(_ turn: Turn, alreadyShown: Bool) async -> Bool {
        guard let pendingCommand = c.pendingConfirmation else { return false }
        c.pendingConfirmation = nil
        guard let yes = ConfirmationReply.classify(turn.text) else { return false }
        let text: String = turn.text
        let language: DetectedLanguage = turn.language
        if !alreadyShown { c.appendMessage(.user, text, language: language) }
        c.records.logMessage(role: "user", text: text, language: language, runID: nil)
        let answer: String = yes ? "yes" : "no"
        Log.agent.info("Confirmation answered: \(answer, privacy: .public)")
        if yes {
            await executeConfirmed(pendingCommand, language: language)
        } else {
            let reply = language == .korean ? "알겠습니다. 취소했습니다." : "Very well, sir. Cancelled."
            finish(reply: reply, language: language, runID: nil)
        }
        return true
    }

    private func logRequest(_ turn: Turn, raw: String, modality: InputModality, confidence: Double?, alreadyShown: Bool) -> String {
        let text: String = turn.text
        let language: DetectedLanguage = turn.language
        let commandID = c.records.logCommand(text: text, modality: modality, language: language, transcript: modality == .voice ? raw : nil,
                                             confidence: confidence, intent: nil)
        if !alreadyShown { c.appendMessage(.user, text, language: language) }
        c.records.logMessage(role: "user", text: text, language: language, runID: nil)
        c.phase = .thinking
        return commandID
    }

    /// Files sent with the message: questions about them are answered with their contents in
    /// context; work on them (convert, pack, patch, fix, modify…) goes to the studio.
    /// Nil when the turn was answered here.
    private func readAttachments(_ attachments: [ChatAttachment], turn: Turn) async -> [ChatAttachment]? {
        let text: String = turn.text
        let language: DetectedLanguage = turn.language
        CrashLog.breadcrumb("turn: reading attachments")
        let files: [ChatAttachment] = await c.waitForAttachments(attachments)
        let korean = language == .korean
        let wordless = text == AttachmentRouting.defaultRequest(korean: korean, count: files.count)
            || text == AttachmentRouting.defaultRequest(korean: !korean, count: files.count)
        let route = AttachmentRouting.route(text: wordless ? "" : text, kinds: files.map(\.category))
        Log.agent.info("Attachments: \(files.count, privacy: .public) file(s) → \(route == .studio ? "studio" : "conversation", privacy: .public)")
        if route == .studio {
            c.showPanel(.studio)
            let reply = await StudioController.shared.importAttachments(files.map(\.url), request: wordless ? "" : text, korean: korean)
            finish(reply: reply, language: language, runID: nil)
            c.rememberAttachments(files)
            return nil
        }
        c.turnAttachments = files
        if !c.appleFM.isAvailable && !(c.deepThinkEnabled && c.deepThink.isAvailable) {
            // No language model here: say what the files contain.
            finish(reply: AttachmentAnswer.describe(files, question: text, korean: korean), language: language, runID: nil)
            c.rememberAttachments(files)
            return nil
        }
        return files
    }

    /// Deterministic grammar + neural decision; nil when the studio or the video studio took the turn.
    private func makePlan(_ turn: Turn, files: [ChatAttachment], commandID: String, modality: InputModality) -> Plan? {
        let text: String = turn.text
        let language: DetectedLanguage = turn.language
        CrashLog.breadcrumb("turn: grammar")
        let parsed = grammar.parse(text)

        // With the studio open, edits are work for the studio's queue ("make the snake faster",
        // "add a timer", "배경을 검게 바꿔"); assistant commands, music, apps and questions are not.
        if files.isEmpty, c.isPanelOpen(.studio), StudioController.shared.active?.product != nil, StudioRouting.isStudioWork(text, parsed: parsed) {
            StudioController.shared.request(text, korean: language == .korean)
            let reply = language == .korean ? "스튜디오 작업 대기열에 추가했습니다. 적용되면 알려 드리겠습니다." : "Added to the studio's queue, sir. I'll tell you when it's done."
            finish(reply: reply, language: language, runID: nil)
            return nil
        }
        // With a video just made, "make it longer" / "밤으로 바꿔줘" / "3D로" change that video.
        if files.isEmpty, VideoStudio.shared.acceptsEdits(panelOpen: c.isPanelOpen(.video)),
           VideoRouting.isVideoEdit(text, parsed: parsed, hasVideo: true, spaceOpen: c.spaceOpen) {
            c.showPanel(.video)
            let reply: String = VideoStudio.shared.refine(text, korean: language == .korean)
            finish(reply: reply, language: language, runID: nil)
            return nil
        }
        let channels = ContextBuilder.channels(for: c, language: language)
        let input = BrainInput(text: text, language: language, isVoice: modality == .voice,
                               grammarConfidence: parsed.confidence,
                               grammarIntent: parsed.commands.first?.intent.intentClass,
                               channels: channels, body: DeviceState.body(),
                               deepThinkAvailable: c.deepThink.isAvailable,
                               deepThinkRequested: c.deepThinkEnabled,
                               tokenBudget: files.isEmpty ? 900 : 1600)
        CrashLog.breadcrumb("turn: brain")
        let decision = c.brain.process(input)
        c.stimulateLattice(decision.activeNeurons)
        CrashLog.breadcrumb("turn: route")

        // Questions about attached files always go to the language model, with the files in context.
        let useFast = files.isEmpty && !parsed.isEmpty && parsed.confidence >= 0.75 && (decision.action == .fastCommand || parsed.confidence >= 0.88)
        let routeKey = useFast ? (parsed.commands.first.map { $0.intent.rawValue } ?? "fastCommand") : decision.action.rawValue
        let estimate = c.timeEstimator.estimate(key: routeKey, cerebellar: decision.cerebellar.predictedSeconds)
        let runID = c.records.beginRun(commandID: commandID, title: String(text.prefix(80)), action: useFast ? "fastCommand" : decision.action.rawValue, estimated: estimate)
        c.currentRunID = runID

        var explanations: [Explanation] = []
        if !useFast && c.timeEstimator.shouldAnnounce(estimate) {
            let phrase = TimeEstimator.phrase(estimate, language: language)
            explanations.append(Explanation(kind: .timeEstimate, text: phrase))
            c.speech.speak(phrase, language: language)
        }
        c.speech.rate = max(0.7, min(1.35, decision.cerebellar.speechRate * (Float(c.records.setting("speechRate") ?? "1") ?? 1)))
        return Plan(parsed: parsed, decision: decision, useFast: useFast, routeKey: routeKey, estimate: estimate,
                    runID: runID, explanations: explanations)
    }

    /// The command path, a clarifying question, or the language model.
    private func run(_ plan: Plan, turn: Turn) async -> (result: AgentTurnResult, violations: Int) {
        let language: DetectedLanguage = turn.language
        if plan.useFast {
            let result = await runCommands(plan.parsed.commands, language: language, runID: plan.runID, original: turn.text)
            return (result, 0)
        }
        if plan.decision.action == .clarify, let guess = plan.parsed.commands.first {
            c.pendingConfirmation = guess
            let q = language == .korean ? "혹시 '\(guess.text)'(을)를 실행하라는 말씀이십니까?" : "Did you mean for me to \(guess.text.lowercased()), sir?"
            c.speech.speak(q, language: language)
            return (AgentTurnResult(reply: q, language: language), 0)
        }
        let decision: BrainDecision = plan.decision
        let useDeep = (decision.action == .deepThink || c.deepThinkEnabled) && c.deepThink.isAvailable && decision.budget.allowDeepThink
        let answer = await runLanguageModel(text: turn.text, language: language, decision: decision, deep: useDeep, runID: plan.runID)
        return (answer.0, answer.1)
    }

    /// Records, learning feedback and the turn's diagnostics.
    private func complete(_ plan: Plan, turn: Turn, result answer: AgentTurnResult, violations: Int) {
        let started: Date = turn.started
        let language: DetectedLanguage = turn.language
        let parsed: GrammarResult = plan.parsed
        let decision: BrainDecision = plan.decision
        let useFast: Bool = plan.useFast
        let runID: String = plan.runID
        guard !Task.isCancelled else {
            c.records.endRun(runID, success: false, actual: Date().timeIntervalSince(started), error: "interrupted")
            pending = PendingFeedback(success: false, seconds: Date().timeIntervalSince(started), violations: 0,
                                      intent: parsed.commands.first?.intent.intentClass, characters: 0, interrupted: true)
            return
        }
        var result: AgentTurnResult = answer
        result.explanations = plan.explanations + result.explanations
        if result.estimatedSeconds == nil { result.estimatedSeconds = plan.estimate }
        let seconds = Date().timeIntervalSince(started)
        c.timeEstimator.record(key: plan.routeKey, seconds: seconds)
        c.records.endRun(runID, success: result.success, actual: seconds,
                         error: result.success ? nil : result.explanations.first { $0.kind == .error }?.text)
        c.records.logTurn(result, runID: runID)
        c.lastTurn = result
        c.currentRunID = nil
        if c.phase == .thinking { c.phase = c.speech.isSpeaking ? .speaking : .listening }
        // Diagnostics only: route, intents and outcome (never the user's words).
        let intents: String = useFast ? parsed.commands.map { $0.intent.rawValue }.joined(separator: ",") : decision.action.rawValue
        let lang: String = language == .korean ? "ko" : "en"
        let route: String = useFast ? "fast" : decision.action.rawValue
        let secs = String(format: "%.2f", seconds)
        let objectCount = c.scene.document.objects.count
        let ok = result.success
        let number = turnCounter
        Log.agent.info("Turn \(number, privacy: .public): lang=\(lang, privacy: .public) route=\(route, privacy: .public) intents=\(intents, privacy: .public) success=\(ok, privacy: .public) \(secs, privacy: .public)s objects=\(objectCount, privacy: .public)")

        pending = PendingFeedback(success: result.success, seconds: seconds, violations: violations,
                                  intent: parsed.commands.first?.intent.intentClass ?? (useFast ? nil : decision.topIntent),
                                  characters: result.reply.count, interrupted: false)
        if turnCounter % 5 == 0 { c.saveBrain() }
        c.lastInteraction = Date()
    }

    // MARK: Fast path

    private func runCommands(_ commands: [Command], language: DetectedLanguage, runID: String, original: String) async -> AgentTurnResult {
        var workflow = Workflow(title: String(original.prefix(60)), originalRequest: original, language: language,
                                steps: commands.map { WorkflowStep(title: $0.text, command: $0) })
        if commands.count > 1 { c.currentWorkflow = workflow }
        return await runWorkflow(&workflow, runID: runID)
    }

    private func runWorkflow(_ workflow: inout Workflow, runID: String) async -> AgentTurnResult {
        let language = workflow.language
        var replies: [String] = []
        var errors: [String] = []
        var artifacts: [String] = []
        var lastCommand: Command?
        var lastSuccess = true
        while let i = workflow.nextPendingIndex {
            if Task.isCancelled { break }
            guard let command = workflow.steps[i].command else { workflow.succeed(step: i, summary: nil); continue }
            if command.intent.requiresConfirmation {
                c.pendingConfirmation = command
                let q = Persona.confirmationQuestion(for: command, language: language)
                workflow.cancel()
                saveCheckpoint(workflow)
                c.speech.speak(q, language: language)
                c.appendMessage(.assistant, q, language: language)
                c.records.logMessage(role: "assistant", text: q, language: language, runID: runID)
                return AgentTurnResult(reply: q, language: language)
            }
            workflow.start(step: i)
            saveCheckpoint(workflow)
            let stepStart = Date()
            CrashLog.breadcrumb("turn: execute " + command.intent.rawValue)
            let outcome = await c.executor.execute(command, language: language, runID: runID)
            if outcome.success {
                workflow.succeed(step: i, summary: outcome.detail.isEmpty ? nil : outcome.detail)
                let reply = outcome.spokenOverride ?? Persona.confirmation(for: command, language: language, detail: outcome.detail, variant: turnCounter)
                if !reply.isEmpty { replies.append(reply) }
            } else {
                workflow.fail(step: i, error: outcome.detail)
                errors.append(outcome.detail)
            }
            artifacts += outcome.artifacts.map { $0.path.replacingOccurrences(of: JarvisPaths.documents.path + "/", with: "") }
            c.records.logStep(runID: runID, index: i, title: command.text, tool: command.intent.rawValue,
                              arguments: command.parameters.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: ", "),
                              result: outcome.detail, status: outcome.success ? .succeeded : .failed,
                              start: stepStart, end: Date(), error: outcome.success ? nil : outcome.detail)
            saveCheckpoint(workflow)
            if workflow.steps.count > 1 { c.currentWorkflow = workflow }
            lastCommand = command
            lastSuccess = outcome.success
            if !outcome.success { break }
        }

        var reply: String
        if errors.isEmpty {
            reply = replies.count <= 2 ? replies.joined(separator: " ") : (replies.last ?? "")
            if replies.count > 2 {
                reply = (language == .korean ? "요청하신 \(replies.count)단계를 모두 마쳤습니다. " : "All \(replies.count) steps are complete, sir. ") + reply
            }
        } else {
            reply = Persona.failurePreamble(language, variant: turnCounter) + " " + (errors.first ?? "")
        }
        if reply.isEmpty { reply = "" }

        var explanations: [Explanation] = []
        if !errors.isEmpty {
            explanations.append(Explanation(kind: .error, text: errors.joined(separator: "\n")))
        }
        if workflow.steps.count > 1 || !errors.isEmpty {
            explanations.append(Explanation(kind: .process, text: workflow.narration(language)))
        }
        let (options, recommendations) = lastCommand.map { optionGenerator.options(after: $0, language: language, success: lastSuccess) } ?? ([], [])

        if !reply.isEmpty {
            c.appendMessage(.assistant, reply, language: language)
            c.records.logMessage(role: "assistant", text: reply, language: language, runID: runID)
            c.speech.speak(reply, language: language)
        }
        if workflow.steps.count > 1 {
            Task { [weak controller = self.c] in
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                controller?.currentWorkflow = nil
            }
        }
        return AgentTurnResult(reply: reply, language: language, explanations: explanations, options: options,
                               recommendations: recommendations, artifactPaths: artifacts, success: errors.isEmpty)
    }

    private func saveCheckpoint(_ workflow: Workflow) {
        c.records.saveCheckpoint(WorkflowCheckpoint(workflow: workflow, savedAt: Date(), context: ["scene": c.scene.documentJSON]))
    }

    /// Resume a workflow interrupted by an app restart (latest checkpoint).
    func resume(_ interrupted: Workflow) async {
        var workflow = interrupted
        let language = workflow.language
        let runID = c.records.beginRun(commandID: nil, title: "Resume: \(workflow.title)", action: "resume", estimated: nil)
        c.currentRunID = runID
        c.currentWorkflow = workflow
        let result = await runWorkflow(&workflow, runID: runID)
        c.records.logTurn(result, runID: runID)
        c.records.endRun(runID, success: result.success, actual: 0, error: nil)
        c.lastTurn = result
        c.currentRunID = nil
        _ = language
    }

    private func executeConfirmed(_ command: Command, language: DetectedLanguage) async {
        let runID = c.records.beginRun(commandID: nil, title: command.text, action: "confirmed", estimated: nil)
        CrashLog.breadcrumb("turn: execute " + command.intent.rawValue)
        let outcome = await c.executor.execute(command, language: language, runID: runID)
        let reply = outcome.success
            ? (outcome.spokenOverride ?? Persona.confirmation(for: command, language: language, detail: outcome.detail))
            : Persona.failurePreamble(language) + " " + outcome.detail
        c.records.endRun(runID, success: outcome.success, actual: 0, error: outcome.success ? nil : outcome.detail)
        let intent: String = command.intent.rawValue
        let ok: Bool = outcome.success
        let objectCount: Int = c.scene.document.objects.count
        Log.agent.info("Confirmed \(intent, privacy: .public): success=\(ok, privacy: .public) objects=\(objectCount, privacy: .public)")
        finish(reply: reply, language: language, runID: runID)
    }

    private func finish(reply: String, language: DetectedLanguage, runID: String?) {
        c.appendMessage(.assistant, reply, language: language)
        c.records.logMessage(role: "assistant", text: reply, language: language, runID: runID)
        c.speech.speak(reply, language: language)
        c.phase = .listening
    }

    // MARK: Language-model path

    private func runLanguageModel(text: String, language: DetectedLanguage, decision: BrainDecision, deep: Bool, runID: String) async -> (AgentTurnResult, Int) {
        let engine: LanguageEngine
        if deep { engine = c.deepThink } else if c.appleFM.isAvailable { engine = c.appleFM } else { engine = c.fallback }
        let charLimit = Int(200 + 900 * decision.cerebellar.verbosity)
        var request = LLMRequest(userText: text, language: language, context: decision.gatedChannels,
                                 withTools: decision.action == .toolUse || decision.topIntent != .smallTalk,
                                 temperature: decision.cerebellar.temperature, maxTokens: decision.cerebellar.maxTokens,
                                 verbosity: decision.cerebellar.verbosity, correction: nil)
        let messageID = c.appendMessage(.assistant, "", language: language, streaming: true)
        var streamed = ""
        // Text from an engine that was given up on (timed out) must not reach the chat later.
        let primaryOpen = StreamGate()
        let onText: (String) -> Void = { [weak controller = self.c] delta in
            guard let controller, primaryOpen.isOpen else { return }
            streamed += delta
            controller.updateMessage(messageID, text: streamed, streaming: true)
            controller.speech.appendStream(delta, language: language)
        }
        let onFallbackText: (String) -> Void = { [weak controller = self.c] delta in
            guard let controller else { return }
            streamed += delta
            controller.updateMessage(messageID, text: streamed, streaming: true)
            controller.speech.appendStream(delta, language: language)
        }

        var llm: LLMResult
        var primaryFailed = false
        do {
            // A hung on-device model must not hang the turn (nor the voice commands queued behind it).
            let ask = request
            let limit: Double = request.withTools ? 45 : 25
            llm = try await withDeadline(seconds: limit) { try await engine.respond(ask, onText: onText) }
        } catch {
            primaryOpen.isOpen = false
            if Task.isCancelled { return (AgentTurnResult(reply: streamed, language: language, success: false), 0) }
            // Fall back to the built-in engine and explain what went wrong (start the reply afresh).
            let cause = String(describing: error)
            Log.agent.error("Language model failed (\(cause, privacy: .public)); using the built-in engine")
            if !streamed.isEmpty {
                c.speech.stop()
                streamed = ""
                c.updateMessage(messageID, text: "", streaming: true)
            }
            primaryFailed = true
            if !c.turnAttachments.isEmpty {
                // Files sent with the question can still be described without a language model.
                let described = AttachmentAnswer.describe(c.turnAttachments, question: text, korean: language == .korean)
                onFallbackText(described)
                llm = LLMResult(reply: described, engineName: "files")
            } else {
                llm = (try? await c.fallback.respond(request, onText: onFallbackText)) ?? LLMResult(reply: "", engineName: "none")
            }
            llm.errorExplanation = language == .korean ? "언어 모델 오류: \(cause)" : "Language model error: \(cause)"
        }
        c.speech.finishStream(language: language)

        // Output control: verify → local repair → (if needed) one corrective regeneration.
        var reply = llm.reply.isEmpty ? streamed : llm.reply
        // A description of the user's own files is shown whole (file contents can be in any language).
        let violations: [ControlViolation] = llm.engineName == "files" ? [] :
            outputControl.verify(reply, expected: language, toolsSucceeded: llm.toolsSucceeded || llm.toolCalls.isEmpty && !Self.claimsAction(reply),
                                 characterLimit: charLimit, forSpeech: !c.voiceMuted)
        let firstAttemptViolations = violations.count
        if !violations.isEmpty {
            let local = violations.filter { $0.isRepairableLocally }
            let remote = violations.filter { !$0.isRepairableLocally }
            reply = outputControl.repair(reply, violations: local, language: language)
            if !remote.isEmpty, !Task.isCancelled, engine !== c.fallback, !primaryFailed {
                request.correction = outputControl.correctionInstruction(for: remote, language: language)
                request.context = []
                c.speech.stop()
                let fix = request
                if let corrected = try? await withDeadline(seconds: 25, { try await engine.respond(fix, onText: { _ in }) }) {
                    let fixed = outputControl.repair(corrected.reply, violations: outputControl.verify(corrected.reply, expected: language,
                                                                                                    toolsSucceeded: corrected.toolsSucceeded,
                                                                                                    characterLimit: charLimit, forSpeech: true).filter { $0.isRepairableLocally },
                                                     language: language)
                    if !fixed.isEmpty {
                        reply = fixed
                        llm.options = corrected.options.isEmpty ? llm.options : corrected.options
                    }
                }
                c.speech.speak(reply, language: language)
            }
        }
        c.updateMessage(messageID, text: reply, streaming: false)
        c.records.logMessage(role: "assistant", text: reply, language: language, runID: runID)

        var explanations: [Explanation] = []
        if !llm.errorExplanation.isEmpty { explanations.append(Explanation(kind: .error, text: llm.errorExplanation)) }
        if !llm.processExplanation.isEmpty || !llm.toolCalls.isEmpty {
            let toolLines = llm.toolCalls.map { "\($0.success ? "✓" : "✗") \($0.name)(\($0.arguments)) — \(String(format: "%.1f", $0.duration))s" }
            let process = ([llm.processExplanation] + toolLines).filter { !$0.isEmpty }.joined(separator: "\n")
            explanations.append(Explanation(kind: .process, text: process))
        }
        if Brain.looksLikeQuestion(text, language: language) {
            explanations.append(Explanation(kind: .answer, text: reply))
        }
        let options = llm.options.prefix(3).map { SuggestedOption(label: $0, utterance: $0) }
        let recommendations = llm.recommendation.isEmpty ? [] : [Recommendation(text: llm.recommendation, utterance: nil)]
        let failed = !llm.errorExplanation.isEmpty || llm.toolCalls.contains { !$0.success } && !llm.toolsSucceeded
        return (AgentTurnResult(reply: reply, language: language, explanations: explanations, options: Array(options),
                                recommendations: recommendations, success: !failed), firstAttemptViolations)
    }

    // MARK: Feedback

    private func deliverPendingFeedback(reaction: String) {
        guard let p = pending else { return }
        pending = nil
        let lower = reaction.lowercased()
        var kind: FeedbackKind = .neutral
        if p.interrupted { kind = .interrupted }
        else if ["no,", "no ", "wrong", "that's not", "not what", "아니", "틀렸", "그게 아니"].contains(where: { lower.hasPrefix($0) || lower.contains($0) }) { kind = .correction }
        else if ["more detail", "explain more", "elaborate", "자세히", "더 설명"].contains(where: { lower.contains($0) }) { kind = .requestedMoreDetail }
        else if ["shorter", "too long", "briefly", "짧게", "간단히", "요약"].contains(where: { lower.contains($0) }) { kind = .requestedBrevity }
        else if ["thank", "great", "perfect", "excellent", "good job", "고마", "감사", "좋아", "완벽", "잘했"].contains(where: { lower.contains($0) }) { kind = .positive }
        c.brain.feedback(BrainOutcome(success: p.success, actualSeconds: p.seconds, feedback: kind,
                                      controlViolations: p.violations, resolvedIntent: p.intent, outputCharacters: p.characters))
    }

    // MARK: Helpers


    static func claimsAction(_ reply: String) -> Bool {
        let l = reply.lowercased()
        return OutputController.englishCompletionClaims.contains { l.contains($0) } || OutputController.koreanCompletionClaims.contains { reply.contains($0) }
    }
}


/// Lets an abandoned stream be shut off (main actor only).
@MainActor
final class StreamGate {
    var isOpen = true
}
