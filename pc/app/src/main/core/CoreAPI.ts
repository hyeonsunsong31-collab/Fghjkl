// Typed access to the original Swift Core through kyora-core. Method names match the bridge
// (pc/core-host/Bridge/API_*.swift); shapes are the Core's Codable JSON.
import type { KyoraCore } from './KyoraCore';
import type { Command, CommandIntent, DetectedLanguage, GrammarResult, SuggestedOption, Recommendation, Workflow } from '../../shared/types';

export type IntentClass = 'command3D' | 'systemControl' | 'question' | 'music' | 'web' | 'appLaunch' | 'deviceControl' | 'creative' | 'smallTalk' | 'unknown';
export type AgentAction = 'fastCommand' | 'toolUse' | 'answer' | 'clarify' | 'deepThink';
export type ChannelKind = 'conversation' | 'scene' | 'device' | 'task' | 'screen' | 'toolResult' | 'profile' | 'memory';
export type FeedbackKind = 'neutral' | 'positive' | 'correction' | 'requestedMoreDetail' | 'requestedBrevity' | 'interrupted';

/** CommandIntent.intentClass (Core/Language/CommandGrammar.swift). */
export function intentClass(intent: CommandIntent): IntentClass {
  switch (intent) {
    case 'wake': case 'sleep': case 'stopSpeaking': case 'muteMic': case 'unmuteMic': case 'muteVoice': case 'unmuteVoice':
    case 'help': case 'showHistory': case 'showBrain': case 'openSettings': case 'resumeTask': case 'cancelTask':
    case 'deepThinkOn': case 'deepThinkOff': case 'setVoice': case 'speakFaster': case 'speakSlower': case 'setLanguage': case 'selfCheck':
      return 'systemControl';
    case 'open3D': case 'close3D': case 'handTrackingOn': case 'handTrackingOff': case 'createObject': case 'generateModel':
    case 'refineModel': case 'setRenderStyle': case 'cloneObject': case 'deleteObject': case 'selectObject': case 'moveObject':
    case 'scaleObject': case 'rotateObject': case 'colorObject': case 'undo': case 'redo': case 'exportModel': case 'saveWallpaper':
    case 'clearScene': case 'resetCamera':
      return 'command3D';
    case 'playMusic': case 'pauseMusic': case 'resumeMusic': case 'stopMusic': case 'nextTrack': return 'music';
    case 'openBrowser': case 'webSearch': case 'openURL': return 'web';
    case 'openApp': return 'appLaunch';
    case 'flashlightOn': case 'flashlightOff': case 'setBrightness': case 'setVolume': case 'batteryStatus': case 'setTimer':
    case 'setAlarm': case 'runShortcut': case 'systemSetting': case 'call': case 'message':
      return 'deviceControl';
    case 'timeQuery': case 'dateQuery': return 'question';
    case 'openStudio': case 'openVideoStudio': return 'systemControl';
    case 'buildProgram': case 'makeVideo': case 'refineVideo': return 'creative';
    case 'cameraOn': case 'cameraOff': case 'switchCamera': case 'screenShareOn': case 'screenShareOff': return 'deviceControl';
    case 'describeScene': return 'question';
  }
}

/** Actions with external side effects that need explicit confirmation. */
export function requiresConfirmation(intent: CommandIntent): boolean {
  return intent === 'call' || intent === 'message' || intent === 'clearScene';
}

export interface BodyState {
  batteryLevel: number;
  isCharging: boolean;
  lowPowerMode: boolean;
  thermalState: number;
  activeTasks?: number;
}

export interface ChannelInput { id: string; kind: ChannelKind; text: string; salience?: number; recency?: number; pinned?: boolean }
export interface GatedChannel { id: string; kind: ChannelKind; text: string; tokenCost: number; salience: number; recency: number; pinned: boolean; gate: number }

export interface CerebellarOutput { predictedSeconds: number; verbosity: number; temperature: number; speechRate: number; maxTokens: number; ttsChunkCharacters: number }
export interface ComputeBudget { maxResponseTokens: number; allowDeepThink: boolean; latticeEventsPerTick: number; [k: string]: unknown }

export interface BrainDecision {
  id: string;
  action: AgentAction;
  actionProbabilities: Record<string, number>;
  gatedChannels: GatedChannel[];
  intentScores: Record<string, number>;
  topIntent: IntentClass;
  cerebellar: CerebellarOutput;
  salience: number;
  urgency: number;
  arousal: unknown;
  budget: ComputeBudget;
  novelty: number;
  activeNeurons: string[];
}

export interface BrainInput {
  text: string;
  language: DetectedLanguage;
  isVoice: boolean;
  grammarConfidence: number;
  grammarIntent?: IntentClass | null;
  channels: ChannelInput[];
  body: BodyState;
  deepThinkAvailable: boolean;
  deepThinkRequested?: boolean;
  tokenBudget?: number;
}

export interface BrainOutcome {
  success: boolean;
  actualSeconds: number;
  feedback: FeedbackKind;
  controlViolations: number;
  resolvedIntent?: IntentClass | null;
  outputCharacters: number;
}

export interface Violation { kind: string; expected?: DetectedLanguage; found?: DetectedLanguage; text?: string; characters?: number; limit?: number; repairableLocally?: boolean }

export interface Episode { id: string; text: string; kind: string; timestamp: number; importance: number; dgCode: number[] }

/** VoiceFeatures (Core/Audio/VoiceSignature.swift). */
export interface VoiceFeatures { cepstrum: number[]; pitchHz: number; pitchSpread: number; voicedSeconds: number; levelDB: number }

export interface WakeMatch { trailingCommand: string; confidence: number; language: DetectedLanguage }

export interface GateContext {
  jarvisSpeaking?: boolean;
  secondsSinceSpeechEnded?: number;
  spokenRecently?: string[];
  typing?: boolean;
  pushToTalk?: boolean;
  secondsSinceLastUtterance?: number;
  lastUtterance?: string;
  userInterrupted?: boolean;
}

export interface AddresseeContext {
  jarvisSpeaking?: boolean;
  secondsSinceJarvisSpoke?: number;
  lastJarvisReply?: string;
  jarvisAskedQuestion?: boolean;
  pendingConfirmation?: boolean;
  lastDirected?: string;
  secondsSinceLastDirected?: number;
  secondsSinceWake?: number;
  mediaPlaying?: boolean;
  voiceSimilarity?: number | null;
  lookingAtScreen?: boolean | null;
  durationSeconds?: number | null;
}

export interface Verdict { directed: boolean; probability: number; cues: string[] }

export class CoreAPI {
  constructor(readonly core: KyoraCore) {}

  call<T = any>(method: string, params: unknown = {}): Promise<T> { return this.core.call<T>(method, params); }

  // Language ------------------------------------------------------------------------------------
  setKnownApps(names: string[]) { return this.call('grammar.setKnownApps', { names }); }
  parse(text: string) { return this.call<GrammarResult>('grammar.parse', { text }); }
  async detect(text: string, previous: DetectedLanguage) { return this.call<{ language: DetectedLanguage; confidence: number; hangulRatio: number }>('lang.detect', { text, previous }); }
  async hangulRatio(text: string) { return (await this.call<{ value: number }>('hangul.ratio', { text })).value; }
  async wakeMatch(text: string) { return (await this.call<{ value: WakeMatch | null }>('wake.match', { text })).value; }
  async matchNamePrefix(text: string) { return (await this.call<{ value: WakeMatch | null }>('wake.matchNamePrefix', { text })).value; }
  async voiceFeatures(samples: Float32Array) { return (await this.call<{ value: VoiceFeatures | null }>('voice.features', { samples })).value; }
  async isStopCommand(text: string) { return (await this.call<{ value: boolean }>('gate.isStopCommand', { text })).value; }
  async confirmClassify(text: string) { return (await this.call<{ value: boolean | null }>('confirm.classify', { text })).value; }
  gateUtterance(text: string, confidence: number, context: GateContext) {
    return this.call<{ accept: boolean; reason?: string }>('gate.utterance', { text, confidence, context });
  }
  async bargeIn(partial: string, context: GateContext) { return (await this.call<{ value: boolean }>('gate.bargeIn', { partial, context })).value; }
  async containsBargeInWord(text: string) { return (await this.call<{ value: boolean }>('gate.containsBargeInWord', { text })).value; }
  async echoSimilarity(heard: string, spoken: string) { return (await this.call<{ value: number }>('gate.echoSimilarity', { heard, spoken })).value; }

  // Brain -----------------------------------------------------------------------------------------
  createBrain(directory?: string, seed?: string) { return this.call<{ h: string; loaded: boolean; error?: string }>('brain.create', { directory, seed }); }
  process(h: string, input: BrainInput) { return this.call<BrainDecision>('brain.process', { h, input }); }
  async feedback(h: string, outcome: BrainOutcome) { return (await this.call<{ reward: number }>('brain.feedback', { h, outcome })).reward; }
  adjustSpeechRate(h: string, faster: boolean) { return this.call('brain.adjustSpeechRate', { h, faster }); }
  wake(h: string) { return this.call('brain.wake', { h }); }
  sleep(h: string) { return this.call('brain.sleep', { h }); }
  setSpeaking(h: string, speaking: boolean) { return this.call('brain.setSpeaking', { h, speaking }); }
  remember(h: string, text: string, kind: string, importance: number) { return this.call<Episode>('brain.remember', { h, text, kind, importance }); }
  recall(h: string, cue: string, k = 5) { return this.call<{ episode: Episode; score: number }[]>('brain.recall', { h, cue, k }); }
  async consolidate(h: string, replays = 32) { return (await this.call<{ value: number }>('brain.consolidate', { h, replays })).value; }
  decay(h: string, factor: number) { return this.call('brain.decay', { h, factor }); }
  saveBrain(h: string, directory: string) { return this.call('brain.save', { h, directory }); }
  brainStats(h: string) { return this.call<any>('brain.stats', { h }); }
  async looksLikeQuestion(text: string, language: DetectedLanguage) { return (await this.call<{ value: boolean }>('brain.looksLikeQuestion', { text, language })).value; }
  budget(body: BodyState) { return this.call<ComputeBudget>('brain.budget', { body }); }
  setLatticeMode(h: string, mode: Record<string, unknown>) { return this.call('lattice.setMode', { h, mode }); }

  // Output control ----------------------------------------------------------------------------------
  verify(text: string, expected: DetectedLanguage, toolsSucceeded: boolean, characterLimit: number, forSpeech: boolean) {
    return this.call<Violation[]>('output.verify', { text, expected, toolsSucceeded, characterLimit, forSpeech });
  }
  async repair(text: string, violations: Violation[], language: DetectedLanguage) { return (await this.call<{ value: string }>('output.repair', { text, violations, language })).value; }
  async correctionInstruction(violations: Violation[], language: DetectedLanguage) { return (await this.call<{ value: string }>('output.correctionInstruction', { violations, language })).value; }
  claims() { return this.call<{ english: string[]; korean: string[] }>('output.claims'); }

  // Persona, options, time, workflows -------------------------------------------------------------------
  async instructions(language: DetectedLanguage, deviceName: string) { return (await this.call<{ value: string }>('persona.instructions', { language, deviceName })).value; }
  async confirmation(command: Command, language: DetectedLanguage, detail: string, variant?: number) {
    return (await this.call<{ value: string }>('persona.confirmation', { command, language, detail, variant })).value;
  }
  async failurePreamble(language: DetectedLanguage, variant?: number) { return (await this.call<{ value: string }>('persona.failurePreamble', { language, variant })).value; }
  async confirmationQuestion(command: Command, language: DetectedLanguage) { return (await this.call<{ value: string }>('persona.confirmationQuestion', { command, language })).value; }
  options(command: Command, language: DetectedLanguage, success: boolean) {
    return this.call<{ options: SuggestedOption[]; recommendations: Recommendation[] }>('options.generate', { command, language, success });
  }
  createTimeEstimator(state?: unknown) { return this.call<{ h: string }>('time.create', { state }); }
  timeRecord(h: string, key: string, seconds: number) { return this.call<unknown>('time.record', { h, key, seconds }); }
  async timeEstimate(h: string, key: string, cerebellar?: number) { return (await this.call<{ value: number }>('time.estimate', { h, key, cerebellar })).value; }
  async timeShouldAnnounce(h: string, seconds: number) { return (await this.call<{ value: boolean }>('time.shouldAnnounce', { h, seconds })).value; }
  timeState(h: string) { return this.call<unknown>('time.state', { h }); }
  async timePhrase(seconds: number, language: DetectedLanguage) { return (await this.call<{ value: string }>('time.phrase', { seconds, language })).value; }
  async narration(workflow: Workflow, language: DetectedLanguage) { return (await this.call<{ value: string }>('workflow.narration', { workflow, language })).value; }
  workflowNew(title: string, originalRequest: string, language: DetectedLanguage, steps: { title: string; command?: Command }[]) {
    return this.call<WorkflowInfo>('workflow.new', { title, originalRequest, language, steps });
  }
  workflowApply(workflow: Workflow, op: 'start' | 'succeed' | 'fail' | 'cancel' | 'interrupt' | 'info', step?: number, extra: { summary?: string | null; error?: string } = {}) {
    return this.call<WorkflowInfo>('workflow.apply', { workflow, op, step, ...extra });
  }
}

export interface WorkflowInfo { workflow: Workflow; nextPendingIndex: number | null; isFinished: boolean; progress: number }
