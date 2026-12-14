// Typed access to the original Swift Core through kyora-core. Method names match the bridge
// (pc/core-host/Bridge/API_*.swift); shapes are the Core's Codable JSON.
import { floats, type KyoraCore } from './KyoraCore';
import type { Command, CommandIntent, DetectedLanguage, GrammarResult, SuggestedOption, Recommendation, Workflow } from '../../shared/types';
import type { HandGestureEvent, SeenHand } from '../../shared/vision';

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
  /** What Kyora said in the last seconds, one text (VoiceGate.Context.spokenRecently is a String). */
  spokenRecently?: string;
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

/** One thing recognised in a picture, with its confidence 0…1 (SceneLabel). */
/** The lattice loop's settings in kyora-core (LatticeLoop.Mode in the bridge). */
export interface LatticeMode {
  periodMs: number;
  panelVisible: boolean;
  paused: boolean;
  panelCap: number;
  idleCap: number;
  synapsesPerSpike: number;
  adaptiveTargetMs: number;
  body: BodyState;
}

export interface SceneLabel { name: string; confidence: number }

/** What Kyora sees in one camera frame, shared screen or picture (Core/Vision/SceneSummary.swift). */
export interface SceneSummary {
  source: 'camera' | 'screen' | 'image';
  labels: SceneLabel[];
  textLines: string[];
  barcodes: string[];
  faces: number;
  people: number;
  animals: string[];
  hands: number;
  fingers?: number | null;
  colors: string[];
  brightness: number;
  /** Seconds since 2001-01-01 (Foundation's reference date); informational only. */
  date: number;
}

export function emptyScene(source: SceneSummary['source']): SceneSummary {
  return { source, labels: [], textLines: [], barcodes: [], faces: 0, people: 0, animals: [], hands: 0, fingers: null, colors: [], brightness: 0.5, date: Date.now() / 1000 - 978_307_200 };
}

/** Hand landmarks in normalised image coordinates (FingerCounter.Hand). */
export interface Point2 { x: number; y: number }
export interface HandLandmarks {
  wrist: Point2;
  thumb: { tip: Point2; ip: Point2; mp: Point2 };
  fingers: { tip: Point2; pip: Point2; mcp: Point2 }[];
}

/** What Kyora understood from one attached file (AttachmentContent). */
export interface AttachmentContent { kindName: string; category: string; summary: string; text: string; scene?: SceneSummary | null }
export interface FileKindInfo { id: string; name: string; category: string; ext: string; isText: boolean }
/** attach.read: `needs` names what the app reads itself (pictures, PDFs, recordings, videos). */
export interface AttachReadResult { kind: FileKindInfo; size: number; content: AttachmentContent | null; needs: 'image' | 'pdf' | 'audio' | 'video' | null }

/** The brain panel's point cloud and the census beside it (brain.cloud). */
export interface BrainCloud {
  systems: { name: string; korean: string; neurons: string }[];
  positions: Float32Array;
  systemOf: Uint8Array;
  count: number;
  logicalSynapses: string;
  totalNeurons: string;
}

export class CoreAPI {
  constructor(readonly core: KyoraCore) {}

  call<T = any>(method: string, params: unknown = {}): Promise<T> { return this.core.call<T>(method, params); }
  /** Answer a reverse call from the core (host.*). */
  handle(method: string, fn: Parameters<KyoraCore['handle']>[1]) { this.core.handle(method, fn); }

  // Language ------------------------------------------------------------------------------------
  setKnownApps(names: string[]) { return this.call('grammar.setKnownApps', { names }); }
  parse(text: string) { return this.call<GrammarResult>('grammar.parse', { text }); }
  async detect(text: string, previous: DetectedLanguage) { return this.call<{ language: DetectedLanguage; confidence: number; hangulRatio: number }>('lang.detect', { text, previous }); }
  async hangulRatio(text: string) { return (await this.call<{ value: number }>('hangul.ratio', { text })).value; }
  async wakeMatch(text: string) { return (await this.call<{ value: WakeMatch | null }>('wake.match', { text })).value; }
  async matchNamePrefix(text: string) { return (await this.call<{ value: WakeMatch | null }>('wake.matchNamePrefix', { text })).value; }
  /** Is this one word a recognition of "Kyora" (WakeWordMatcher.isAssistantName)? */
  async isAssistantName(word: string) { return (await this.call<{ value: boolean }>('wake.isAssistantName', { text: word })).value; }
  /** Kyora's texture on one spoken sentence (VoiceFX.apply, ".kyora"). */
  async voiceTexture(samples: Float32Array, sampleRate: number): Promise<Float32Array> {
    const r = await this.call<{ samples: Uint8Array }>('fx.apply', { samples, sampleRate });
    return floats(r.samples);
  }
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
  /** The brain panel's point cloud (BrainPanel.prepare): positions x, y, z per point and each point's system. */
  async brainCloud(): Promise<BrainCloud> {
    const r = await this.call<any>('brain.cloud');
    return { ...r, positions: floats(r.positions), systemOf: new Uint8Array(r.systemOf) };
  }
  async looksLikeQuestion(text: string, language: DetectedLanguage) { return (await this.call<{ value: boolean }>('brain.looksLikeQuestion', { text, language })).value; }
  budget(body: BodyState) { return this.call<ComputeBudget>('brain.budget', { body }); }
  setLatticeMode(h: string, mode: LatticeMode) { return this.call('lattice.setMode', { h, mode }); }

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

  // Attachments ----------------------------------------------------------------------------------------
  async attachRead(path: string, name?: string): Promise<AttachReadResult> {
    const r = await this.call<AttachReadResult>('attach.read', { path, name });
    // Swift's encoder leaves nil fields out.
    return { ...r, content: r.content ?? null, needs: r.needs ?? null };
  }
  async attachRoute(text: string, kinds: string[]): Promise<'studio' | 'conversation'> {
    return (await this.call<{ value: string }>('attach.route', { text, kinds })).value === 'studio' ? 'studio' : 'conversation';
  }
  async attachDefaultRequest(korean: boolean, count: number) { return (await this.call<{ value: string }>('attach.defaultRequest', { korean, count })).value; }
  async attachTargetFormat(text: string) { return (await this.call<{ value: string | null }>('attach.targetFormat', { text })).value; }
  async attachDescribe(files: { name: string; content: AttachmentContent | null }[], question: string, korean: boolean) {
    return (await this.call<{ value: string }>('attach.describe', { files, question, korean })).value;
  }
  attachSniff(bytes: Uint8Array, filename?: string) { return this.call<FileKindInfo>('attach.sniff', { bytes, filename }); }
  async attachInspect(bytes: Uint8Array, filename: string) { return (await this.call<{ value: string }>('attach.inspect', { bytes, filename })).value; }

  // Scenes (camera, shared screen, pictures) -------------------------------------------------------------
  async sceneSentence(scene: SceneSummary, korean: boolean) { return (await this.call<{ value: string }>('vision.sentence', { scene, korean })).value; }
  async sceneReadOut(scene: SceneSummary, korean: boolean) { return (await this.call<{ value: string }>('vision.readOut', { scene, korean })).value; }
  async sceneFingerAnswer(scene: SceneSummary, korean: boolean) { return (await this.call<{ value: string }>('vision.fingerAnswer', { scene, korean })).value; }
  async sceneColorAnswer(scene: SceneSummary, korean: boolean) { return (await this.call<{ value: string }>('vision.colorAnswer', { scene, korean })).value; }
  async sceneContextText(scene: SceneSummary) { return (await this.call<{ value: string }>('vision.contextText', { scene })).value; }
  async colorName(r: number, g: number, b: number) { return (await this.call<{ value: string }>('vision.colorName', { r, g, b })).value; }
  fingers(hands: HandLandmarks[]) { return this.call<{ total: number; perHand: number[] }>('vision.fingers', { hands }); }
  /** VisionEngine.summarize: 24 × 24 colour samples (r, g, b from 0 to 1) → the main colour names and the brightness. */
  palette(rgb: number[]) { return this.call<{ colors: string[]; brightness: number }>('vision.palette', { rgb }); }

  // Hand gestures (HandGestureInterpreter) -----------------------------------------------------------------
  /** An interpreter for the front camera (mirrored, so moving the hand right moves the pointer right). */
  async gestureCreate(mirrored = true) { return (await this.call<{ h: string }>('gesture.create', { mirrored })).h; }
  /** One camera frame's hands → what they did (pinch to grab, two hands to scale and twist). */
  async gestureProcess(h: string, hands: SeenHand[], time: number): Promise<HandGestureEvent[]> {
    const dto = hands.map((hand) => ({
      thumbTip: hand.thumb.tip, indexTip: hand.fingers[0].tip, wrist: hand.wrist, middleMCP: hand.fingers[1].mcp,
      confidence: hand.confidence, chirality: hand.chirality ?? undefined,
    }));
    const events = await this.call<{ kind: string; x?: number; y?: number; value?: number }[]>('gesture.process', { h, hands: dto, time });
    const out: HandGestureEvent[] = [];
    for (const e of events) {
      const point = { x: e.x ?? 0.5, y: e.y ?? 0.5 };
      switch (e.kind) {
        case 'pointer': case 'grabBegan': case 'grabMoved': case 'grabEnded': out.push({ kind: e.kind, point }); break;
        case 'twoHandScale': out.push({ kind: 'twoHandScale', ratio: e.value ?? 1 }); break;
        case 'twoHandRotate': out.push({ kind: 'twoHandRotate', radians: e.value ?? 0 }); break;
        case 'twoHandBegan': case 'twoHandEnded': case 'handsLost': out.push({ kind: e.kind }); break;
      }
    }
    return out;
  }
}

export interface WorkflowInfo { workflow: Workflow; nextPendingIndex: number | null; isFinished: boolean; progress: number }
