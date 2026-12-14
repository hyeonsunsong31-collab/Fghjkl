// Runs one conversational turn end to end (Agent/Orchestrator.swift):
//
// input → language detection → command grammar → brain decision (thalamic context gating,
// basal-ganglia action selection, cerebellar control parameters, time prediction) → fast command
// execution or language model with tools (streamed to speech) → output control (verify / repair /
// regenerate) → logging of every artefact → learning feedback to the brain.
import type { JarvisController } from './JarvisController';
import type { AgentTurnResult, Command, DetectedLanguage, Explanation, InputModality, Recommendation, SuggestedOption, Workflow } from '../../shared/types';
import type { BrainDecision, FeedbackKind, IntentClass, Violation } from '../core/CoreAPI';
import { intentClass, requiresConfirmation } from '../core/CoreAPI';
import { contextChannels } from './ContextBuilder';
import { DeviceState } from '../support/DeviceState';
import { withDeadline, llmResult, toolsSucceeded, type LanguageEngine, type LLMRequest, type LLMResult } from '../llm/types';
import { swiftNow } from '../memory/RecordKeeper';
import { JarvisPaths } from '../paths';
import { CrashLog } from '../support/CrashLog';
import type { ChatAttachment } from '../chat/Attachments';
import { Log } from '../support/log';
import { randomUUID } from 'node:crypto';
import { isJustTheName } from '../voice/AssistantName';

interface PendingFeedback { success: boolean; seconds: number; violations: number; intent: IntentClass | null; characters: number; interrupted: boolean }

export class CancelledError extends Error { constructor() { super('cancelled'); } }

export function turnResult(reply: string, language: DetectedLanguage, extra: Partial<AgentTurnResult> = {}): AgentTurnResult {
  return { reply, language, explanations: [], options: [], recommendations: [], estimatedSeconds: null, artifactPaths: [], success: true, ...extra };
}

const charCount = (s: string) => [...s].length;

export class Orchestrator {
  private turnCounter = 0;
  /** Bookkeeping of the previous turn, judged when the next input arrives. */
  private pending: PendingFeedback | null = null;
  private claims?: { english: string[]; korean: string[] };

  constructor(private readonly c: JarvisController) {}

  noteInterruption() { if (this.pending) this.pending.interrupted = true; }

  /**
   * `alreadyShown`: the request is already in the chat (shown the moment it was submitted).
   * `attachments`: files sent with the message. `signal`: aborts when the turn is cancelled.
   */
  async handle(raw: string, modality: InputModality, languageHint: DetectedLanguage | null, confidence: number | null,
    alreadyShown: boolean, attachments: ChatAttachment[], signal: AbortSignal): Promise<void> {
    const c = this.c;
    let text = raw.trim();
    if (!text) return;
    this.turnCounter++;
    const started = Date.now();

    // Typed or spoken wake phrase with a trailing command.
    const wake = await c.core.wakeMatch(text);
    if (wake) {
      if (!wake.trailingCommand) {
        // An explicit wake phrase is always answered with the wake response.
        c.respondToWake();
        return;
      }
      if (!c.isAwake) c.wake(modality);
      text = wake.trailingCommand;
    } else if (await isJustTheName(text, (w) => c.core.isAssistantName(w))) {
      // Called by name ("Kyora?", "쿄라야"): answered at once, as the wake phrase is.
      c.respondToWake(modality);
      return;
    }

    // Language: follow the user's language automatically (or the fixed mode).
    const detected = languageHint ?? await c.detectLanguage(text);
    const language: DetectedLanguage = c.languageMode === 'korean' ? 'ko' : c.languageMode === 'english' ? 'en' : detected;
    c.currentLanguage = language;
    c.speechInput.noteLanguage(language);

    // Judge the previous turn from this reaction, then teach the brain.
    await this.deliverPendingFeedback(text);

    // Pending confirmation (calls, messages, clearing the scene): yes / no by voice, text or button.
    const pendingCommand = c.pendingConfirmation;
    if (pendingCommand) {
      c.pendingConfirmation = null;
      const yes = await c.core.confirmClassify(text);
      if (yes !== null) {
        if (!alreadyShown) c.appendMessage('user', text, language);
        c.records.logMessage('user', text, language, null);
        Log.agent.info(`Confirmation answered: ${yes ? 'yes' : 'no'}`);
        if (yes) await this.executeConfirmed(pendingCommand, language);
        else this.finish(language === 'ko' ? '알겠습니다. 취소했습니다.' : 'Very well, sir. Cancelled.', language, null);
        return;
      }
    }

    const commandID = c.records.logCommand(text, modality, language, modality === 'voice' ? raw : null, confidence, null);
    if (!alreadyShown) c.appendMessage('user', text, language);
    c.records.logMessage('user', text, language, null);
    c.phase = 'thinking';

    // Files sent with the message: questions about them are answered with their contents in
    // context; work on them (convert, pack, patch, fix, modify…) goes to the studio.
    let files: ChatAttachment[] = [];
    if (attachments.length) {
      CrashLog.breadcrumb('turn: reading attachments');
      files = await c.waitForAttachments(attachments);
      const korean = language === 'ko';
      const wordless = text === await c.attachmentDefaultRequest(korean, files.length) || text === await c.attachmentDefaultRequest(!korean, files.length);
      const route = await c.attachmentRoute(wordless ? '' : text, files.map((f) => f.category));
      Log.agent.info(`Attachments: ${files.length} file(s) → ${route === 'studio' ? 'studio' : 'conversation'}`);
      if (route === 'studio') {
        c.showPanel('studio');
        const reply = await c.studio.importAttachments(files.map((f) => f.path), wordless ? '' : text, korean);
        this.finish(reply, language, null);
        c.rememberAttachments(files);
        return;
      }
      c.turnAttachments = files;
      if (!c.localLLM.isAvailable) {
        // No language model here: say what the files contain.
        this.finish(await c.attachmentDescribe(files, text, korean), language, null);
        c.rememberAttachments(files);
        return;
      }
    }
    try {
      await this.turn(text, raw, modality, language, files, commandID, started, signal);
    } finally {
      c.rememberAttachments(files);
    }
  }

  private async turn(text: string, raw: string, modality: InputModality, language: DetectedLanguage, files: ChatAttachment[],
    commandID: string, started: number, signal: AbortSignal) {
    const c = this.c;
    // Deterministic grammar + neural decision.
    CrashLog.breadcrumb('turn: grammar');
    const parsed = await c.core.parse(text);

    // With the studio open, edits are work for the studio's queue ("make the snake faster",
    // "add a timer", "배경을 검게 바꿔"); assistant commands, music, apps and questions are not.
    if (!files.length && c.activePanel === 'studio' && c.studio.hasActiveProduct && await c.studio.isStudioWork(text, parsed)) {
      c.studio.request(text, language === 'ko');
      this.finish(language === 'ko' ? '스튜디오 작업 대기열에 추가했습니다. 적용되면 알려 드리겠습니다.' : "Added to the studio's queue, sir. I'll tell you when it's done.", language, null);
      return;
    }
    // With a video just made, "make it longer" / "밤으로 바꿔줘" / "3D로" change that video.
    if (!files.length && c.video.acceptsEdits(c.activePanel === 'video') && await c.video.isVideoEdit(text, parsed, c.spaceOpen)) {
      c.showPanel('video');
      this.finish(await c.video.refine(text, language === 'ko'), language, null);
      return;
    }
    const channels = await contextChannels(c, language);
    CrashLog.breadcrumb('turn: brain');
    const decision = await c.core.process(c.brain, {
      text, language, isVoice: modality === 'voice',
      grammarConfidence: parsed.confidence,
      grammarIntent: parsed.commands[0] ? intentClass(parsed.commands[0].intent) : null,
      channels, body: DeviceState.body(),
      deepThinkAvailable: c.deepThink.isAvailable,
      deepThinkRequested: c.deepThinkEnabled,
      tokenBudget: c.performance.tokenBudget(files.length > 0),
    });
    CrashLog.breadcrumb('turn: route');

    // Questions about attached files always go to the language model, with the files in context.
    const useFast = !files.length && parsed.commands.length > 0 && parsed.confidence >= 0.75 && (decision.action === 'fastCommand' || parsed.confidence >= 0.88);
    const routeKey = useFast ? (parsed.commands[0]?.intent ?? 'fastCommand') : decision.action;
    const estimate = await c.core.timeEstimate(c.timeEstimator, routeKey, decision.cerebellar.predictedSeconds);
    const runID = c.records.beginRun(commandID, [...text].slice(0, 80).join(''), useFast ? 'fastCommand' : decision.action, estimate);
    c.currentRunID = runID;

    const explanations: Explanation[] = [];
    if (!useFast && await c.core.timeShouldAnnounce(c.timeEstimator, estimate)) {
      const phrase = await c.core.timePhrase(estimate, language);
      explanations.push({ kind: 'timeEstimate', text: phrase });
      c.speech.speak(phrase, language);
    }
    c.speech.rate = Math.max(0.7, Math.min(1.35, decision.cerebellar.speechRate * (Number(c.records.setting('speechRate') ?? '1') || 1)));

    let result: AgentTurnResult;
    let violations = 0;
    if (useFast) {
      result = await this.runCommands(parsed.commands, language, runID, text, signal);
    } else if (decision.action === 'clarify' && parsed.commands[0]) {
      const guess = parsed.commands[0];
      c.pendingConfirmation = guess;
      const q = language === 'ko' ? `혹시 '${guess.text}'(을)를 실행하라는 말씀이십니까?` : `Did you mean for me to ${guess.text.toLowerCase()}, sir?`;
      result = turnResult(q, language);
      c.speech.speak(q, language);
    } else {
      const useDeep = (decision.action === 'deepThink' || c.deepThinkEnabled) && c.deepThink.isAvailable && decision.budget.allowDeepThink;
      [result, violations] = await this.runLanguageModel(text, language, decision, useDeep, runID, signal);
    }
    if (signal.aborted) {
      c.records.endRun(runID, false, (Date.now() - started) / 1000, 'interrupted');
      this.pending = { success: false, seconds: (Date.now() - started) / 1000, violations: 0,
        intent: parsed.commands[0] ? intentClass(parsed.commands[0].intent) : null, characters: 0, interrupted: true };
      return;
    }

    result.explanations = [...explanations, ...result.explanations];
    if (result.estimatedSeconds == null) result.estimatedSeconds = estimate;
    const seconds = (Date.now() - started) / 1000;
    await c.core.timeRecord(c.timeEstimator, routeKey, seconds);
    c.records.endRun(runID, result.success, seconds, result.success ? null : (result.explanations.find((e) => e.kind === 'error')?.text ?? null));
    c.records.logTurn(result, runID);
    c.lastTurn = result;
    c.currentRunID = null;
    if (c.phase === 'thinking') c.phase = c.speech.isSpeaking ? 'speaking' : 'listening';
    // Diagnostics only: route, intents and outcome (never the user's words).
    const intents = useFast ? parsed.commands.map((x) => x.intent).join(',') : decision.action;
    Log.agent.info(`Turn ${this.turnCounter}: lang=${language} route=${useFast ? 'fast' : decision.action} intents=${intents} success=${result.success} ${seconds.toFixed(2)}s objects=${c.scene.objectCount}`);

    this.pending = { success: result.success, seconds, violations,
      intent: parsed.commands[0] ? intentClass(parsed.commands[0].intent) : (useFast ? null : decision.topIntent),
      characters: charCount(result.reply), interrupted: false };
    if (this.turnCounter % 5 === 0) void c.saveBrain();
    c.lastInteraction = Date.now();
  }

  // Fast path ---------------------------------------------------------------------------------------

  private async runCommands(commands: Command[], language: DetectedLanguage, runID: string, original: string, signal: AbortSignal): Promise<AgentTurnResult> {
    const info = await this.c.core.workflowNew([...original].slice(0, 60).join(''), original, language, commands.map((x) => ({ title: x.text, command: x })));
    if (commands.length > 1) this.c.currentWorkflow = info.workflow;
    return this.runWorkflow(info.workflow, runID, signal);
  }

  private async runWorkflow(start: Workflow, runID: string, signal?: AbortSignal): Promise<AgentTurnResult> {
    const c = this.c;
    let workflow = start;
    const language = workflow.language;
    const replies: string[] = [];
    const errors: string[] = [];
    const artifacts: string[] = [];
    let lastCommand: Command | null = null;
    let lastSuccess = true;
    let info = await c.core.workflowApply(workflow, 'info');
    while (info.nextPendingIndex != null) {
      if (signal?.aborted) break;
      const i = info.nextPendingIndex;
      const command = workflow.steps[i].command;
      if (!command) {
        info = await c.core.workflowApply(workflow, 'succeed', i, { summary: null });
        workflow = info.workflow;
        continue;
      }
      if (requiresConfirmation(command.intent)) {
        c.pendingConfirmation = command;
        const q = await c.core.confirmationQuestion(command, language);
        info = await c.core.workflowApply(workflow, 'cancel');
        workflow = info.workflow;
        this.saveCheckpoint(workflow, info.progress, info.isFinished);
        c.speech.speak(q, language);
        c.appendMessage('assistant', q, language);
        c.records.logMessage('assistant', q, language, runID);
        return turnResult(q, language);
      }
      info = await c.core.workflowApply(workflow, 'start', i);
      workflow = info.workflow;
      this.saveCheckpoint(workflow, info.progress, info.isFinished);
      const stepStart = new Date();
      CrashLog.breadcrumb('turn: execute ' + command.intent);
      const outcome = await c.executor.execute(command, language, runID);
      const detail = outcome.detail ?? '';
      if (outcome.success) {
        info = await c.core.workflowApply(workflow, 'succeed', i, { summary: detail || null });
        const reply = outcome.spokenOverride ?? await c.core.confirmation(command, language, detail, this.turnCounter);
        if (reply) replies.push(reply);
      } else {
        info = await c.core.workflowApply(workflow, 'fail', i, { error: detail });
        errors.push(detail);
      }
      workflow = info.workflow;
      const docs = JarvisPaths.documents.replaceAll('\\', '/') + '/';
      artifacts.push(...(outcome.artifacts ?? []).map((p) => p.replaceAll('\\', '/').replace(docs, '')));
      c.records.logStep(runID, i, command.text, command.intent,
        Object.entries(command.parameters).map(([k, v]) => `${k}=${v}`).sort().join(', '),
        detail, outcome.success ? 'succeeded' : 'failed', stepStart, new Date(), outcome.success ? null : detail);
      this.saveCheckpoint(workflow, info.progress, info.isFinished);
      if (workflow.steps.length > 1) c.currentWorkflow = workflow;
      lastCommand = command;
      lastSuccess = outcome.success;
      if (!outcome.success) break;
    }

    let reply: string;
    if (!errors.length) {
      reply = replies.length <= 2 ? replies.join(' ') : (replies[replies.length - 1] ?? '');
      if (replies.length > 2) reply = (language === 'ko' ? `요청하신 ${replies.length}단계를 모두 마쳤습니다. ` : `All ${replies.length} steps are complete, sir. `) + reply;
    } else {
      reply = (await c.core.failurePreamble(language, this.turnCounter)) + ' ' + (errors[0] ?? '');
    }

    const explanations: Explanation[] = [];
    if (errors.length) explanations.push({ kind: 'error', text: errors.join('\n') });
    if (workflow.steps.length > 1 || errors.length) explanations.push({ kind: 'process', text: await c.core.narration(workflow, language) });
    const { options, recommendations } = lastCommand ? await c.core.options(lastCommand, language, lastSuccess) : { options: [], recommendations: [] };

    if (reply) {
      c.appendMessage('assistant', reply, language);
      c.records.logMessage('assistant', reply, language, runID);
      c.speech.speak(reply, language);
    }
    if (workflow.steps.length > 1) {
      const id = workflow.id;
      setTimeout(() => { if (c.currentWorkflow?.id === id) c.currentWorkflow = null; }, 6000);
    }
    return turnResult(reply, language, { explanations, options, recommendations, artifactPaths: artifacts, success: errors.length === 0 });
  }

  private saveCheckpoint(workflow: Workflow, progress: number, finished: boolean) {
    this.c.records.saveCheckpoint({ workflow, savedAt: swiftNow(), context: { scene: this.c.scene.documentJSON } }, progress, finished);
  }

  /** Resume a workflow interrupted by an app restart (latest checkpoint). */
  async resume(interrupted: Workflow): Promise<void> {
    const c = this.c;
    const runID = c.records.beginRun(null, `Resume: ${interrupted.title}`, 'resume', null);
    c.currentRunID = runID;
    c.currentWorkflow = interrupted;
    const result = await this.runWorkflow(interrupted, runID);
    c.records.logTurn(result, runID);
    c.records.endRun(runID, result.success, 0, null);
    c.lastTurn = result;
    c.currentRunID = null;
  }

  private async executeConfirmed(command: Command, language: DetectedLanguage) {
    const c = this.c;
    const runID = c.records.beginRun(null, command.text, 'confirmed', null);
    CrashLog.breadcrumb('turn: execute ' + command.intent);
    const outcome = await c.executor.execute(command, language, runID);
    const detail = outcome.detail ?? '';
    const reply = outcome.success
      ? (outcome.spokenOverride ?? await c.core.confirmation(command, language, detail))
      : (await c.core.failurePreamble(language)) + ' ' + detail;
    c.records.endRun(runID, outcome.success, 0, outcome.success ? null : detail);
    Log.agent.info(`Confirmed ${command.intent}: success=${outcome.success} objects=${c.scene.objectCount}`);
    this.finish(reply, language, runID);
  }

  private finish(reply: string, language: DetectedLanguage, runID: string | null) {
    const c = this.c;
    c.appendMessage('assistant', reply, language);
    c.records.logMessage('assistant', reply, language, runID);
    c.speech.speak(reply, language);
    c.phase = 'listening';
  }

  // Language-model path -------------------------------------------------------------------------------

  private async runLanguageModel(text: string, language: DetectedLanguage, decision: BrainDecision, deep: boolean, runID: string,
    signal: AbortSignal): Promise<[AgentTurnResult, number]> {
    const c = this.c;
    let engine: LanguageEngine;
    if (deep) engine = c.deepThink; else if (c.localLLM.isAvailable) engine = c.localLLM; else engine = c.fallback;
    const charLimit = Math.trunc(200 + 900 * decision.cerebellar.verbosity);
    const request: LLMRequest = {
      userText: text, language, context: decision.gatedChannels,
      withTools: decision.action === 'toolUse' || decision.topIntent !== 'smallTalk',
      temperature: decision.cerebellar.temperature, maxTokens: decision.cerebellar.maxTokens,
      verbosity: decision.cerebellar.verbosity, correction: null,
      images: await c.visionImagesFor(text),
    };
    const messageID = c.appendMessage('assistant', '', language, true);
    let streamed = '';
    // Text from an engine that was given up on (timed out) must not reach the chat later.
    let primaryOpen = true;
    const onText = (delta: string) => {
      if (!primaryOpen || signal.aborted) return;
      streamed += delta;
      c.updateMessage(messageID, streamed, true);
      c.speech.appendStream(delta, language);
    };
    const onFallbackText = (delta: string) => {
      streamed += delta;
      c.updateMessage(messageID, streamed, true);
      c.speech.appendStream(delta, language);
    };

    let llm: LLMResult;
    let primaryFailed = false;
    try {
      // A hung model must not hang the turn (nor the voice commands queued behind it).
      const limit = c.performance.deadline(engine, request.withTools ? 45 : 25, request.maxTokens, request.withTools);
      llm = await withDeadline(limit, (s) => engine.respond(request, onText, s), signal);
    } catch (error: any) {
      primaryOpen = false;
      if (signal.aborted) return [turnResult(streamed, language, { success: false }), 0];
      // Fall back to the built-in engine and explain what went wrong (start the reply afresh).
      const cause = error?.message ?? String(error);
      Log.agent.error(`Language model failed (${cause}); using the built-in engine`);
      if (streamed) {
        c.speech.stop();
        streamed = '';
        c.updateMessage(messageID, '', true);
      }
      primaryFailed = true;
      if (c.turnAttachments.length) {
        // Files sent with the question can still be described without a language model.
        const described = await c.attachmentDescribe(c.turnAttachments, text, language === 'ko');
        onFallbackText(described);
        llm = llmResult(described, 'files');
      } else {
        llm = await c.fallback.respond(request, onFallbackText).catch(() => llmResult('', 'none'));
      }
      llm.errorExplanation = language === 'ko' ? `언어 모델 오류: ${cause}` : `Language model error: ${cause}`;
    }
    c.speech.finishStream(language);

    // Output control: verify → local repair → (if needed) one corrective regeneration.
    let reply = llm.reply || streamed;
    // A description of the user's own files is shown whole (file contents can be in any language).
    const violations: Violation[] = llm.engineName === 'files' ? [] :
      await c.core.verify(reply, language, toolsSucceeded(llm) || (llm.toolCalls.length === 0 && !(await this.claimsAction(reply))), charLimit, !c.voiceMuted);
    const firstAttemptViolations = violations.length;
    if (violations.length) {
      const local = violations.filter((v) => v.repairableLocally);
      const remote = violations.filter((v) => !v.repairableLocally);
      reply = await c.core.repair(reply, local, language);
      if (remote.length && !signal.aborted && engine !== c.fallback && !primaryFailed) {
        const fix: LLMRequest = { ...request, correction: await c.core.correctionInstruction(remote, language), context: [], images: undefined };
        c.speech.stop();
        try {
          const limit = c.performance.deadline(engine, 25, fix.maxTokens, fix.withTools);
          const corrected = await withDeadline(limit, (s) => engine.respond(fix, () => {}, s), signal);
          const again = (await c.core.verify(corrected.reply, language, toolsSucceeded(corrected), charLimit, true)).filter((v) => v.repairableLocally);
          const fixed = await c.core.repair(corrected.reply, again, language);
          if (fixed) {
            reply = fixed;
            if (corrected.options.length) llm.options = corrected.options;
          }
        } catch { /* keep the locally repaired reply */ }
        if (!signal.aborted) c.speech.speak(reply, language);
      }
    }
    c.updateMessage(messageID, reply, false);
    c.records.logMessage('assistant', reply, language, runID);

    const explanations: Explanation[] = [];
    if (llm.errorExplanation) explanations.push({ kind: 'error', text: llm.errorExplanation });
    if (llm.processExplanation || llm.toolCalls.length) {
      const toolLines = llm.toolCalls.map((t) => `${t.success ? '✓' : '✗'} ${t.name}(${t.arguments}) — ${t.duration.toFixed(1)}s`);
      explanations.push({ kind: 'process', text: [llm.processExplanation, ...toolLines].filter(Boolean).join('\n') });
    }
    if (await c.core.looksLikeQuestion(text, language)) explanations.push({ kind: 'answer', text: reply });
    const options: SuggestedOption[] = llm.options.slice(0, 3).map((o) => ({ id: randomUUID().toUpperCase(), label: o, utterance: o }));
    const recommendations: Recommendation[] = llm.recommendation ? [{ id: randomUUID().toUpperCase(), text: llm.recommendation, utterance: null }] : [];
    const failed = !!llm.errorExplanation || (llm.toolCalls.some((t) => !t.success) && !toolsSucceeded(llm));
    return [turnResult(reply, language, { explanations, options, recommendations, success: !failed }), firstAttemptViolations];
  }

  // Feedback ------------------------------------------------------------------------------------------

  private async deliverPendingFeedback(reaction: string) {
    const p = this.pending;
    if (!p) return;
    this.pending = null;
    const lower = reaction.toLowerCase();
    let kind: FeedbackKind = 'neutral';
    if (p.interrupted) kind = 'interrupted';
    else if (['no,', 'no ', 'wrong', "that's not", 'not what', '아니', '틀렸', '그게 아니'].some((w) => lower.startsWith(w) || lower.includes(w))) kind = 'correction';
    else if (['more detail', 'explain more', 'elaborate', '자세히', '더 설명'].some((w) => lower.includes(w))) kind = 'requestedMoreDetail';
    else if (['shorter', 'too long', 'briefly', '짧게', '간단히', '요약'].some((w) => lower.includes(w))) kind = 'requestedBrevity';
    else if (['thank', 'great', 'perfect', 'excellent', 'good job', '고마', '감사', '좋아', '완벽', '잘했'].some((w) => lower.includes(w))) kind = 'positive';
    await this.c.core.feedback(this.c.brain, { success: p.success, actualSeconds: p.seconds, feedback: kind,
      controlViolations: p.violations, resolvedIntent: p.intent, outputCharacters: p.characters }).catch(() => 0);
    await this.c.refreshBrainStats();
  }

  private async claimsAction(reply: string): Promise<boolean> {
    this.claims ??= await this.c.core.claims();
    const l = reply.toLowerCase();
    return this.claims.english.some((x) => l.includes(x)) || this.claims.korean.some((x) => reply.includes(x));
  }
}
