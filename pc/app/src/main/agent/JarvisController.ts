// The central state of Kyora: owns every service and exposes the UI state
// (Agent/JarvisController.swift). The observable state is mirrored to the HUD renderers: every
// change marks its key, and the changes are sent together at the end of the tick.
import { EventEmitter } from 'node:events';
import { randomUUID } from 'node:crypto';
import type {
  AddresseeMode, AgentTurnResult, AssistantPhase, ChatMessage, Command, ControllerState, DetectedLanguage, IgnoredSpeech,
  InputModality, LanguageMode, Panel, SetupState, SuggestedOption, VoiceState, Workflow,
} from '../../shared/types';
import { BUILD } from '../../shared/types';
import type { MessageOp } from '../../shared/ipc';
import type { CoreAPI } from '../core/CoreAPI';
import type { RecordKeeper } from '../memory/RecordKeeper';
import type { SpeechOutputService } from '../voice/SpeechOutputService';
import type { SpeechInputService } from '../voice/SpeechInputService';
import type { AddresseeService, AddresseeVerdict } from '../voice/AddresseeService';
import type { LocalLLMEngine } from '../llm/LocalLLMEngine';
import type { DeepThinkEngine } from '../llm/DeepThinkEngine';
import type { FallbackEngine } from '../llm/FallbackEngine';
import type { SceneController } from '../space/SceneController';
import type { HandTrackingService } from '../space/HandTrackingService';
import type { CameraVisionService } from '../vision/CameraVisionService';
import type { ScreenShareService } from '../vision/ScreenShareService';
import type { WebAgent } from '../tools/WebAgent';
import type { MusicService } from '../tools/MusicService';
import type { PersonalDataTools } from '../tools/PersonalDataTools';
import type { StudioController } from '../studio/StudioController';
import type { VideoStudio } from '../video/VideoStudio';
import type { PerformanceProfile } from '../support/PerformanceProfile';
import type { LocalRuntime } from '../runtime/types';
import { ChatAttachment, attachmentDefaultRequest } from '../chat/Attachments';
import { FastCommandExecutor } from './FastCommandExecutor';
import { Orchestrator } from './Orchestrator';
import { ToolRegistry } from '../tools/ToolRegistry';
import { StartupGuard } from '../support/StartupGuard';
import { CrashLog } from '../support/CrashLog';
import { InputDiagnostics } from '../support/InputDiagnostics';
import { DeviceState } from '../support/DeviceState';
import { StallSampler } from '../support/StallSampler';
import { JarvisPaths } from '../paths';
import { Log } from '../support/log';

/** The wake response (Persona.wakeResponse). */
export const WAKE_RESPONSE = 'Kyora at your service, sir.';

type Role = ChatMessage['role'];

/** Observable fields (each change is sent to the HUD). */
interface Observed {
  phase: AssistantPhase;
  micMuted: boolean;
  voiceMuted: boolean;
  handTrackingEnabled: boolean;
  spaceOpen: boolean;
  activePanel: Panel | null;
  partialTranscript: string;
  inputLevel: number;
  lastTurn: AgentTurnResult | null;
  currentWorkflow: Workflow | null;
  deepThinkEnabled: boolean;
  languageMode: LanguageMode;
  currentLanguage: DetectedLanguage;
  pendingConfirmation: Command | null;
  statusNote: string;
  kokoroStatus: string;
  kokoroProgress: number | null;
  interruptedWorkflow: Workflow | null;
  englishVoice: string;
  busy: boolean;
  typing: boolean;
  composing: boolean;
  voiceState: VoiceState;
  lastHeard: string;
  voiceNote: string;
  pushToTalkActive: boolean;
  recentlyIgnored: IgnoredSpeech | null;
  addresseeMode: AddresseeMode;
  attentionEnabled: boolean;
  showInputCheck: boolean;
  llmStatus: string;
  desktopMode: string;
  controlScore: number;
  setup: SetupState | null;
  spacePinned: boolean;
  renderStyle: 'auto' | 'hologram' | 'solid';
  spaceShown: boolean;
}

const OBSERVED_DEFAULTS: Observed = {
  phase: 'asleep', micMuted: false, voiceMuted: false, handTrackingEnabled: false, spaceOpen: false, activePanel: null,
  partialTranscript: '', inputLevel: 0, lastTurn: null, currentWorkflow: null, deepThinkEnabled: false, languageMode: 'auto',
  currentLanguage: 'en', pendingConfirmation: null, statusNote: '', kokoroStatus: '—', kokoroProgress: null,
  interruptedWorkflow: null, englishVoice: 'bf_emma', busy: false, typing: false, composing: false, voiceState: { kind: 'off' },
  lastHeard: '', voiceNote: '', pushToTalkActive: false, recentlyIgnored: null, addresseeMode: 'smart', attentionEnabled: false,
  showInputCheck: false, llmStatus: 'stopped', desktopMode: 'starting', controlScore: 0.5, setup: null,
  spacePinned: false, renderStyle: 'auto', spaceShown: false,
};

export type { MessageOp };

export interface ControllerServices {
  core: CoreAPI;
  records: RecordKeeper;
  speech: SpeechOutputService;
  speechInput: SpeechInputService;
  addressee: AddresseeService;
  localLLM: LocalLLMEngine;
  deepThink: DeepThinkEngine;
  fallback: FallbackEngine;
  scene: SceneController;
  hands: HandTrackingService;
  vision: CameraVisionService;
  screenShare: ScreenShareService;
  web: WebAgent;
  music: MusicService;
  personal: PersonalDataTools;
  studio: StudioController;
  video: VideoStudio;
  performance: PerformanceProfile;
}

export interface JarvisController extends Observed {}

export class JarvisController extends EventEmitter {
  static shared: JarvisController;
  private readonly s: Observed = { ...OBSERVED_DEFAULTS };
  private dirty = new Set<keyof Observed>();
  private flushScheduled = false;

  messages: ChatMessage[] = [];
  /** Files waiting in the input bar, sent with the next message. */
  attachments: ChatAttachment[] = [];
  /** Files of the current turn (their contents go into the context). */
  turnAttachments: ChatAttachment[] = [];
  /** Files of the last turns, for follow-up questions. */
  recentAttachments: ChatAttachment[] = [];

  // Services
  readonly core: CoreAPI;
  readonly records: RecordKeeper;
  readonly speech: SpeechOutputService;
  readonly speechInput: SpeechInputService;
  readonly addressee: AddresseeService;
  readonly localLLM: LocalLLMEngine;
  readonly deepThink: DeepThinkEngine;
  readonly fallback: FallbackEngine;
  readonly scene: SceneController;
  readonly hands: HandTrackingService;
  readonly vision: CameraVisionService;
  readonly screenShare: ScreenShareService;
  readonly web: WebAgent;
  readonly music: MusicService;
  readonly personal: PersonalDataTools;
  readonly studio: StudioController;
  readonly video: VideoStudio;
  readonly performance: PerformanceProfile;
  readonly executor: FastCommandExecutor;
  readonly orchestrator: Orchestrator;
  /** Core handles: the brain and the time estimator. */
  brain = '';
  timeEstimator = '';

  currentRunID: string | null = null;
  lastInteraction = Date.now();
  /** When Kyora last woke (the wake phrase or a button), and when the latest speech began and ended. */
  wokeAt = 0;
  private speechStartedAt: number | null = null;
  private speechEndedAt: number | null = null;
  /** When the user last cut Kyora off mid-sentence. */
  lastSpeechInterruption = 0;

  private pendingLink: { url: string; title: string } | null = null;
  private ignoredClear?: NodeJS.Timeout;
  private listenSupervisor?: NodeJS.Timeout;
  private idleTimer?: NodeJS.Timeout;
  private lastListenAttempt = 0;
  private lastTypingActivity = 0;
  /** Ends "typing" for text left in the closed field (see `expireComposing`). */
  private composingExpiry?: NodeJS.Timeout;
  private lastUtteranceText = '';
  private lastUtteranceTime = 0;
  private queuedVoice: { text: string; language: DetectedLanguage | null; confidence: number | null }[] = [];
  private turnStarted = 0;
  private turnToken = '';
  private currentTurnModality: InputModality | null = null;
  private currentTurn: AbortController | null = null;
  private lastLevelUpdate = 0;
  private shownNotes = new Map<string, number>();
  private possibleBargeIn = false;
  private started = false;
  private startupListeningDone = false;
  private userAskedToListen = false;
  private languageCache = new Map<string, DetectedLanguage>();

  constructor(services: ControllerServices) {
    super();
    this.core = services.core;
    this.records = services.records;
    this.speech = services.speech;
    this.speechInput = services.speechInput;
    this.addressee = services.addressee;
    this.localLLM = services.localLLM;
    this.deepThink = services.deepThink;
    this.fallback = services.fallback;
    this.scene = services.scene;
    this.hands = services.hands;
    this.vision = services.vision;
    this.screenShare = services.screenShare;
    this.web = services.web;
    this.music = services.music;
    this.personal = services.personal;
    this.studio = services.studio;
    this.video = services.video;
    this.performance = services.performance;
    this.executor = new FastCommandExecutor(this);
    this.orchestrator = new Orchestrator(this);
    JarvisController.shared = this;
    ToolRegistry.shared.controller = this;
  }

  // Observable state ---------------------------------------------------------------------------------

  private mark(key: keyof Observed) {
    this.dirty.add(key);
    if (this.flushScheduled) return;
    this.flushScheduled = true;
    setImmediate(() => this.flush());
  }

  private flush() {
    this.flushScheduled = false;
    if (!this.dirty.size) return;
    const patch: Partial<ControllerState> = {};
    for (const k of this.dirty) (patch as any)[k] = this.s[k];
    this.dirty.clear();
    if ('typing' in patch) patch.hudPaused = this.hudPaused;
    this.emit('state', patch);
  }

  /** Re-send computed fields (deep think availability, speaking, the HUD pause). */
  touch(...extra: (keyof ControllerState)[]) {
    const patch: Partial<ControllerState> = {};
    for (const k of extra) (patch as any)[k] = (this.snapshot() as any)[k];
    this.emit('state', patch);
  }

  get isAwake() { return this.phase !== 'asleep'; }
  /** A full-screen app (a game, a video) covers the desktop. */
  fullscreenApp = false;
  /** The HUD's animations rest while typing, while a video is made (the GPU is busy) and while a
   *  full-screen app covers the desktop. */
  get hudPaused() { return this.typing || this.video.isWorking || this.fullscreenApp; }

  /** Runs the first-boot download (set by the setup service). */
  setupRunner?: () => Promise<boolean>;

  /** The onboarding card's "Download": the AI engines and models. */
  async startSetup(): Promise<boolean> {
    if (!this.setupRunner) return false;
    return this.setupRunner();
  }

  /** The desktop helper saw a full-screen app come or go. */
  setFullscreenApp(active: boolean) {
    if (this.fullscreenApp === active) return;
    this.fullscreenApp = active;
    this.performance.fullscreenApp = active;
    Log.app.info(`Full-screen app ${active ? 'in front: the HUD rests' : 'gone: the HUD animates again'}`);
    this.touch('hudPaused');
  }

  snapshot(): ControllerState {
    return {
      ...this.s,
      messages: this.messages,
      deepThinkAvailable: this.deepThink.isAvailable,
      attachments: this.attachments.map((a) => a.chip()),
      hudPaused: this.hudPaused,
      speaking: this.speech.isSpeaking,
      nowPlaying: this.music.nowPlaying,
      musicPlaying: this.music.isPlaying,
      visionOn: this.vision.isOn,
      screenSharing: this.screenShare.isSharing,
      visionCaption: this.vision.caption,
      visionStatus: this.vision.status,
      screenStatus: this.screenShare.status,
      visionBack: this.vision.usingBackCamera,
      visionCollapsed: this.vision.windowCollapsed,
      visionCamera: this.vision.isOn ? this.vision.hub?.deviceId ?? null : null,
      screenCaption: this.screenShare.caption,
    };
  }

  /** The brain's control score changes with each outcome (the status bar shows it). */
  async refreshBrainStats() {
    const stats = await this.core.brainStats(this.brain).catch(() => null);
    if (stats && typeof stats.controlScore === 'number') this.controlScore = stats.controlScore;
  }

  // Startup ------------------------------------------------------------------------------------------

  /** Restores settings and handles the checkpoint (the original's init). */
  async prepare() {
    let mark = Date.now();
    const step = (name: string) => { Log.app.info(`Launch: ${name} in ${((Date.now() - mark) / 1000).toFixed(2)}s`); mark = Date.now(); };
    // A damaged saved brain must not end every launch: if loading it ever does, the next launch
    // starts with a fresh one (and says so).
    const brain = await this.core.createBrain(StartupGuard.run('brain memory') ? JarvisPaths.brain : undefined);
    this.brain = brain.h;
    if (brain.error) Log.memory.error(`Brain: ${brain.error}`);
    step('brain');
    this.fallback.recall = async (text) => {
      const r = (await this.core.recall(this.brain, text, 1))[0];
      return r ? { text: r.episode.text, score: r.score } : null;
    };
    await this.addressee.load();
    await this.restoreSettings();
    step('settings');
    this.wireServices();
    this.wireStudio();
    this.wireVideo();
    this.wireVision();
    step('wiring');
    const checkpoint = this.records.latestUnfinishedCheckpoint();
    if (checkpoint) {
      const info = await this.core.workflowApply(checkpoint.workflow, 'interrupt');
      this.interruptedWorkflow = info.workflow;
    }
    step('checkpoint');
    await this.refreshBrainStats();
    this.restoreConversation();
  }

  /** The last messages of earlier sessions, shown dimmed above the new conversation (records persist). */
  private restoreConversation() {
    const recent = this.records.recentMessages(30).reverse();
    if (!recent.length) return;
    this.messages = recent.map((m) => ({
      id: m.id, role: (m.role === 'user' || m.role === 'assistant' ? m.role : 'system') as Role, text: m.text,
      language: (m.language === 'ko' ? 'ko' : 'en') as DetectedLanguage, timestamp: m.timestamp, isStreaming: false,
      attachmentNames: [], restored: true,
    }));
    this.emit('messages', { op: 'reset', messages: this.messages } satisfies MessageOp);
  }

  /** Called once the HUD is up (the original's first `appBecameActive`). */
  start() {
    if (this.started) return;
    this.started = true;
    if (process.env.KYORA_SKIP_ONBOARDING === '1') this.records.setSetting('onboarded', '1');
    if (process.env.KYORA_NO_MIC === '1') this.micMuted = true;
    const onboarded = this.records.setting('onboarded') === '1';
    if (!onboarded) this.activePanel = 'onboarding';
    // Tell the user (and whoever helps them) why the previous session ended, if it crashed.
    this.reportPreviousCrash();
    this.startListeningSupervisor();
    const startAwake = onboarded && process.env.KYORA_START_ASLEEP !== '1';
    void (async () => {
      // Awake from the start: just talk (or type) to Kyora. "Go to sleep" still works.
      if (StartupGuard.run('wake') && startAwake) this.wake('button', false, false);
      // Listening starts at once whenever it is allowed: no wake phrase, no button to hold.
      if (StartupGuard.run('listening') && !this.micMuted && onboarded) {
        void this.speechInput.start();
        await sleep(200);
        for (let waited = 0; this.speechInput.isStarting && waited < 40; waited++) await sleep(100);
      }
      this.startupListeningDone = true;
      if (StartupGuard.run('brain activity')) {
        this.startLatticeLoop();
        await sleep(600);
      }
      if (StartupGuard.run('language model')) {
        this.localLLM.prewarm();
        await sleep(600);
      }
      if (StartupGuard.run('voice model')) await this.loadKokoroIfInstalled();
      StartupGuard.step('running');
      await sleep(8000);
      StartupGuard.finished();
    })();
    // Scripted conversation for automated end-to-end tests:
    // KYORA_SCRIPT="open the 3D space || make three red cubes || clone it twice".
    const script = process.env.KYORA_SCRIPT;
    if (script) this.runScript(script);
  }

  /** The previous session's crash, and what the start-up guard switched off because of it. */
  private reportPreviousCrash() {
    const lines: string[] = [];
    const report = CrashLog.previousReport;
    const failed = StartupGuard.previousFailure;
    if (report) {
      const reason = report.split('\n').filter(Boolean).slice(0, 3).join(' · ');
      lines.push('⚠︎ 지난 실행이 비정상 종료되었습니다 · The previous session crashed: ' + reason);
    } else if (failed && failed !== 'launch' && failed !== 'running') {
      lines.push(`⚠︎ 지난 실행이 시작 단계 '${failed}'에서 끝났습니다 · The previous launch ended while starting '${failed}'.`);
    }
    if (StartupGuard.disabled.size) {
      const off = [...StartupGuard.disabled].sort().join(', ');
      lines.push(`안전하게 시작하려고 끈 기능: ${off} — 입력 점검 화면(대화창 아래 상태 줄)에서 다시 켤 수 있습니다 · Switched off to start safely: ${off} — switch it back on in the input check (the status line under the chat).`);
    }
    if (!lines.length) return;
    lines.push('(문서 › Kyora › Logs › previous-crash.txt · startup.txt)');
    this.appendMessage('assistant', lines.join('\n'), this.currentLanguage);
    InputDiagnostics.note('Previous session: ' + (failed ?? 'crashed'));
  }

  /** The input check's "switch back on" for a start-up step the guard had switched off. */
  enableStartupStep(name: string) {
    StartupGuard.enable(name);
    InputDiagnostics.note('Start-up step switched back on: ' + name);
    switch (name) {
      case 'wake': this.wake('button', false); break;
      case 'listening': this.listenNow(); break;
      case 'brain activity': this.startLatticeLoop(); break;
      case 'language model': this.localLLM.prewarm(); break;
      case 'voice model': void this.loadKokoroIfInstalled(); break;
    }
  }

  /** Automatic listening is on: not switched off by the start-up guard, or asked for by the user. */
  private get listeningAllowed() { return this.userAskedToListen || !StartupGuard.isDisabled('listening'); }

  /** Keeps the microphone listening: if it is off while it should be on, it is started again. */
  private startListeningSupervisor() {
    if (this.listenSupervisor) clearInterval(this.listenSupervisor);
    this.listenSupervisor = setInterval(() => this.superviseListening(), 3000);
  }

  private superviseListening() {
    if (!this.startupListeningDone || !this.listeningAllowed) return;
    if (this.micMuted || this.pushToTalkActive) return;
    if (this.records.setting('onboarded') !== '1') return;
    if (this.speechInput.isRunning || this.speechInput.isStarting) return;
    if (this.voiceState.kind === 'denied' || this.voiceState.kind === 'unavailable') return;
    const wait = this.voiceState.kind === 'failed' ? 20 : 3;
    if ((Date.now() - this.lastListenAttempt) / 1000 < wait) return;
    this.lastListenAttempt = Date.now();
    Log.voice.info('Listening supervisor: the microphone was off; starting it');
    void this.speechInput.start();
  }

  /** TALK clicked: listen now, hands-free — wake up, microphone on, a fresh recognition session. */
  listenNow() {
    this.userAskedToListen = true;
    this.lastInteraction = Date.now();
    this.speech.stop();
    this.voiceNote = '';
    this.recentlyIgnored = null;
    if (this.records.setting('onboarded') !== '1') {
      this.records.setSetting('onboarded', '1');
      if (this.activePanel === 'onboarding') this.showPanel(null);
    }
    if (this.micMuted) {
      this.micMuted = false;
      this.records.setSetting('micMuted', '0');
      this.emit('presence');
    }
    if (!this.isAwake) this.wake('button', false);
    this.speechInput.mode = 'conversation';
    this.speechInput.ensureListening(true);
    Log.voice.info('TALK clicked: listening hands-free');
  }

  /** Submits each `||`-separated command in turn, waiting for the previous turn (and its reply). */
  private runScript(script: string) {
    const commands = script.split('||').map((s) => s.trim()).filter(Boolean);
    void (async () => {
      await sleep(3000);
      for (const command of commands) {
        Log.agent.info(`Script command: ${command}`);
        this.submit(command, 'text');
        // Up to 30 s per command (finding and loading a song takes a while).
        for (let ticks = 0; (this.currentTurn || this.speech.isSpeaking) && ticks < 120; ticks++) await sleep(250);
        await sleep(800);
      }
      this.emit('scriptFinished');
    })();
  }

  /** Studio results reach the conversation like any other reply. */
  private wireStudio() {
    this.studio.onFinished = (korean, outcome, link) => {
      const language: DetectedLanguage = korean ? 'ko' : 'en';
      let text = outcome.summary;
      const problems = outcome.checks.filter((c) => c.startsWith('✗'));
      if (problems.length) text += '\n' + problems.slice(0, 3).join('\n');
      this.appendMessage('assistant', text, language);
      this.records.logMessage('assistant', text, language, null);
      if (link) this.offerLink(link, korean ? '결과물 열기' : 'Open the result');
      if (outcome.ok) this.speech.speak(korean ? '완성했습니다. 스튜디오에서 바로 확인하실 수 있습니다.' : "It's ready, sir. You can try it in the studio now.", language);
    };
  }

  /** A finished video reaches the conversation, and the video studio opens on it. */
  private wireVideo() {
    this.video.onFinished = (made, sentence) => {
      const language: DetectedLanguage = this.video.korean ? 'ko' : 'en';
      this.appendMessage('assistant', sentence, language);
      this.records.logMessage('assistant', sentence, language, null);
      if (made) {
        this.showPanel('video');
        this.speech.speak(language === 'ko' ? '영상이 완성되었습니다. 영상 스튜디오에서 바로 보실 수 있습니다.' : "The video is ready, sir. It's playing in the video studio.", language);
      } else {
        this.speech.speak(sentence, language);
      }
    };
  }

  // Files sent to Kyora ------------------------------------------------------------------------------

  /** Files picked, dropped or pasted: copied into Kyora's inbox and read in the background. */
  attach(paths: string[]) {
    for (const p of paths) {
      const item = new ChatAttachment(p);
      this.attachments.push(item);
      item.onChange = () => this.touch('attachments');
      void item.copyAndRead(this.core);
    }
    this.touch('attachments');
  }

  removeAttachment(id: string) {
    this.attachments = this.attachments.filter((a) => a.id !== id);
    this.touch('attachments');
  }

  /** The files of a message with their contents (waits up to `timeout` for files still being read). */
  async waitForAttachments(files: ChatAttachment[], timeout = 40): Promise<ChatAttachment[]> {
    const started = Date.now();
    while ((Date.now() - started) / 1000 < timeout) {
      if (files.every((f) => f.content || f.failed)) break;
      await sleep(200);
    }
    for (const f of files) if (!f.content) f.state = 'failed';
    return files;
  }

  /** Keep the files of the last turns for follow-up questions. */
  rememberAttachments(files: ChatAttachment[]) {
    if (!files.length) return;
    this.recentAttachments = [...files, ...this.recentAttachments].slice(0, 5);
    this.turnAttachments = [];
  }

  attachmentDefaultRequest(korean: boolean, count: number) { return attachmentDefaultRequest(this.core, korean, count); }
  async attachmentRoute(text: string, kinds: string[]): Promise<'studio' | 'conversation'> {
    return this.core.attachRoute(text, kinds).catch(() => 'conversation' as const);
  }
  async attachmentDescribe(files: ChatAttachment[], question: string, korean: boolean): Promise<string> {
    return this.core.attachDescribe(files.map((f) => f.dto()), question, korean)
      .catch(() => files.map((f) => f.contextText(600)).join('\n\n'));
  }

  /** Pictures for the vision model when the question is about what the camera or the screen shows. */
  async visionImagesFor(_text: string): Promise<string[] | undefined> {
    const images: string[] = [];
    if (this.vision.isOn && this.vision.latestImage) images.push(this.vision.latestImage);
    if (this.screenShare.isSharing && this.screenShare.latestImage) images.push(this.screenShare.latestImage);
    for (const f of this.turnAttachments) if (f.imageDataURL) images.push(f.imageDataURL);
    return images.length ? images : undefined;
  }

  /** New screenshots shared during the conversation are described as they arrive. */
  private wireVision() {
    this.vision.onChange = () => this.touch('visionOn', 'visionCaption', 'visionStatus', 'visionBack', 'visionCollapsed', 'visionCamera');
    this.screenShare.onChange = () => this.touch('screenSharing', 'screenStatus', 'screenCaption');
    // Captions follow the conversation's language.
    this.vision.korean = () => this.currentLanguage === 'ko';
    this.screenShare.korean = () => this.currentLanguage === 'ko';
    this.music.on('changed', () => this.touch('nowPlaying', 'musicPlaying'));
    this.screenShare.onScreenshot = (sentence) => {
      const ko = this.currentLanguage === 'ko';
      const text = (ko ? '화면을 봤습니다. ' : 'I can see your screen, sir. ') + sentence(ko);
      this.appendMessage('assistant', text, this.currentLanguage);
      this.records.logMessage('assistant', text, this.currentLanguage, null);
      this.speech.speak(text, this.currentLanguage);
    };
  }

  private async restoreSettings() {
    // Once, with this version: input settings left by earlier versions go back to the defaults that
    // keep typing and hands-free listening working.
    if (this.records.setting('inputDefaultsVersion') !== '2') {
      this.records.setSetting('micMuted', '0');
      this.records.setSetting('idleMinutes', '0');
      this.speechInput.resetVoiceProcessing();
      this.records.setSetting('inputDefaultsVersion', '2');
      Log.voice.info('Input settings reset to the hands-free defaults (once)');
    }
    this.micMuted = this.records.setting('micMuted') === '1';
    this.voiceMuted = this.records.setting('voiceMuted') === '1';
    const v = this.records.setting('voice');
    // The voice became a British woman's; an older saved man's voice moves to the default.
    if (v) this.englishVoice = BRITISH_VOICES.includes(v) ? v : 'bf_emma';
    const m = this.records.setting('languageMode');
    if (m === 'auto' || m === 'korean' || m === 'english') this.languageMode = m;
    const r = Number(this.records.setting('speechRate'));
    if (this.records.setting('speechRate') && Number.isFinite(r)) this.speech.rate = r;
    let estimator: unknown;
    try { estimator = JSON.parse(this.records.setting('timeEstimator') ?? 'null'); } catch { estimator = null; }
    this.timeEstimator = (await this.core.createTimeEstimator(estimator ?? undefined).catch(() => this.core.createTimeEstimator())).h;
    this.speech.muted = this.voiceMuted;
    this.speech.englishVoice = this.englishVoice;
    this.speechInput.languageMode = this.languageMode;
    this.addresseeMode = this.addressee.mode;
    this.attentionEnabled = this.addressee.attentionEnabled;
  }

  private wireServices() {
    this.speechInput.onWake = (match) => {
      // The wake phrase and "Kyora, …" are the user's own voice talking to Kyora.
      this.addressee.enrollCurrentVoice('wake phrase');
      this.wokeAt = Date.now();
      this.wake('voice');
      if (match.trailingCommand) this.submit(match.trailingCommand, 'voice', match.language);
    };
    this.speechInput.onPartial = (text) => {
      this.partialTranscript = text;
      this.noteWordsHeard();
      void this.checkBargeIn(text);
    };
    this.speechInput.onUtterance = (text, language, confidence) => {
      this.partialTranscript = '';
      this.noteWordsHeard();
      InputDiagnostics.note(`Speech recognised: ${[...text].length} characters, ${language}, confidence ${confidence.toFixed(2)}`);
      void this.handleHeard(text, language, confidence).catch((e: any) => {
        // Never lose what the user said without a trace.
        Log.voice.error(`Handling heard speech failed: ${e?.stack ?? e}`);
        InputDiagnostics.note('Speech handling failed: ' + String(e?.message ?? e).slice(0, 160));
      });
    };
    this.speechInput.onState = (state) => {
      this.voiceState = state;
      const name = state.kind + ('message' in state ? `(${state.message})` : 'en' in state ? `(${state.en})` : '');
      Log.voice.info(`Voice state: ${name}`);
      InputDiagnostics.note('Voice: ' + name);
    };
    this.speechInput.onNothingHeard = () => {
      const ko = this.currentLanguage === 'ko';
      this.appendMessage('assistant', ko ? '잘 듣지 못했습니다. 다시 한 번 말씀해 주십시오.' : "I didn't catch that, sir. Please say it again.", this.currentLanguage);
    };
    this.speechInput.onSpeechActivity = (speaking) => {
      if (speaking) this.speechStartedAt = Date.now(); else this.speechEndedAt = Date.now();
      if (speaking && this.speech.isSpeaking) this.possibleBargeIn = true;
    };
    this.speechInput.onVoice = (features) => {
      const jarvisTalking = this.speech.isSpeaking || this.speech.secondsSinceSpeechEnded < 0.6;
      void this.addressee.noteVoice(features, jarvisTalking);
    };
    this.speechInput.onLevel = (level) => this.updateLevel(level);
    this.speechInput.onError = (message) => {
      InputDiagnostics.lastError = message;
      InputDiagnostics.note('Voice problem: ' + message);
      this.reportVoiceProblem(message);
    };
    this.speechInput.onDiagnostic = (line) => InputDiagnostics.note(line);
    this.speechInput.onSilentMicrophone = (silent) => {
      if (!silent) { this.voiceNote = ''; this.statusNote = ''; return; }
      const ko = this.currentLanguage === 'ko';
      this.reportVoiceProblem(ko
        ? '마이크에서 소리가 전혀 들어오지 않습니다. 노트북의 마이크 끄기 키(레노버는 보통 F4, 불이 켜져 있으면 꺼진 상태)를 확인하시고, Windows 설정 › 개인 정보 및 보안 › 마이크에서 "마이크 액세스"와 "데스크톱 앱이 마이크에 액세스하도록 허용"이 켜져 있는지 확인해 주십시오.'
        : 'The microphone delivers no sound at all. Check the laptop\'s microphone key (F4 on most Lenovo laptops; lit means muted), and in Windows Settings › Privacy & security › Microphone that "Microphone access" and "Let desktop apps access your microphone" are on.', true);
    };

    this.speech.onSpeakingChanged = (speaking) => {
      Log.voice.info(`Speaking ${speaking ? 'started' : 'ended'}`);
      if (speaking) {
        this.phase = 'speaking';
        void this.core.setSpeaking(this.brain, true);
      } else if (this.phase === 'speaking') {
        this.phase = 'listening';
        void this.core.setSpeaking(this.brain, false);
        this.possibleBargeIn = false;
      }
      this.touch('speaking');
      this.updateLattice();
      if (!speaking) this.freshSessionAfterSpeech();
    };
    // JarvisController.handleHandEvents: the hands work the 3D space while it is open.
    this.hands.onEvents = (events) => { if (this.spaceOpen) this.scene.handleHandEvents(events); };
    this.hands.onOverlay = (points, on) => this.scene.showHands(points, on);
  }

  /** Words came from the recogniser (for the input check; at most one entry every 3 s). */
  private noteWordsHeard() {
    const now = Date.now();
    const previous = InputDiagnostics.lastWords ?? 0;
    InputDiagnostics.lastWords = now;
    if (now - previous > 3000) InputDiagnostics.note('Hearing words');
  }

  /** Without echo cancellation the microphone heard Kyora's own sentence: once it has finished (and
   *  its sound has died away), recognition starts afresh, so what the user says next is not mixed
   *  with Kyora's words. */
  private freshSessionAfterSpeech() {
    if (this.speechInput.voiceProcessingEnabled) return;
    setTimeout(() => {
      if (this.speech.isSpeaking || !this.speechInput.isRunning || this.speechInput.pushToTalkActive) return;
      this.speechInput.restartAll();
    }, 350);
  }

  /** Addressed by name, or a command the grammar recognises clearly ("pause", "다음 곡"). */
  async isMeantForJarvis(text: string): Promise<boolean> {
    const lower = text.toLowerCase();
    if (['kyora', '쿄라', '교라', '꾜라'].some((n) => lower.includes(n))) return true;
    const parsed = await this.core.parse(text);
    return parsed.commands.length > 0 && parsed.confidence >= 0.8;
  }

  // Wake / sleep -------------------------------------------------------------------------------------

  /** `listen: false` leaves starting the microphone to the caller (the guarded start-up). */
  wake(source: InputModality, speak = true, listen = true) {
    CrashLog.breadcrumb('wake');
    this.lastInteraction = Date.now();
    const wasAsleep = !this.isAwake;
    if (wasAsleep) this.wokeAt = Date.now();
    this.phase = 'listening';
    void this.core.wake(this.brain);
    this.speechInput.mode = 'conversation';
    if (listen && !this.micMuted) this.speechInput.ensureListening();
    if (wasAsleep && speak) {
      this.appendMessage('assistant', WAKE_RESPONSE, 'en');
      this.records.logMessage('assistant', WAKE_RESPONSE, 'en', null);
      this.speech.speak(WAKE_RESPONSE, 'en');
    }
    this.localLLM.prewarm();
    this.scheduleIdleSleep();
    this.emit('awake', true);
    this.addressee.updateAttention(true);
    CrashLog.breadcrumb('awake');
    void source;
  }

  /** The onboarding "Begin" button: remember onboarding, close the card, wake up and answer. */
  completeOnboarding() {
    CrashLog.breadcrumb('onboarding: begin');
    this.records.setSetting('onboarded', '1');
    this.showPanel(null);
    this.userAskedToListen = true;
    this.respondToWake('button');
    if (!this.micMuted) void this.speechInput.start();
  }

  /** Speak "Kyora at your service, sir." — always, even when already awake. */
  respondToWake(source: InputModality = 'text') {
    if (!this.isAwake) this.wake(source, false);
    else { this.lastInteraction = Date.now(); this.scheduleIdleSleep(); }
    this.wokeAt = Date.now();
    this.speech.stop();
    this.appendMessage('assistant', WAKE_RESPONSE, 'en');
    this.records.logMessage('assistant', WAKE_RESPONSE, 'en', null);
    this.speech.speak(WAKE_RESPONSE, 'en');
    Log.agent.info(`Wake response (${source})`);
  }

  /** The emergency wake button: always answers and makes sure Kyora is listening again. */
  emergencyWake() {
    CrashLog.breadcrumb('emergency wake');
    Log.agent.info('Emergency wake pressed');
    if (this.activePanel === 'onboarding') {
      this.records.setSetting('onboarded', '1');
      this.showPanel(null);
    }
    this.cancelCurrentTurn();
    // Fresh recognition sessions (and a restarted microphone if it had stopped).
    if (!this.micMuted) this.speechInput.ensureListening(true);
    this.respondToWake('button');
  }

  /** Answer Kyora's "Shall I …?" question with the on-screen Yes / No buttons. */
  answerConfirmation(yes: boolean) {
    const ko = this.currentLanguage === 'ko';
    this.submit(yes ? (ko ? '네' : 'Yes') : (ko ? '아니요' : 'No'), 'button', this.currentLanguage);
  }

  async sleep() {
    this.phase = 'asleep';
    void this.core.sleep(this.brain);
    this.speechInput.mode = 'wakeOnly';
    this.partialTranscript = '';
    if (this.idleTimer) clearInterval(this.idleTimer);
    // Asleep, Kyora neither looks nor watches the screen (privacy, power).
    this.vision.stop();
    this.screenShare.stop();
    this.addressee.updateAttention(false);
    await this.saveBrain();
    this.emit('awake', false);
  }

  /** Return to wake-word listening after a long silence (0, the default, = stay awake). */
  private scheduleIdleSleep() {
    if (this.idleTimer) clearInterval(this.idleTimer);
    this.idleTimer = setInterval(() => {
      if (!this.isAwake) { clearInterval(this.idleTimer); return; }
      const minutes = Number(this.records.setting('idleMinutes') ?? '0') || 0;
      if (minutes <= 0) return;
      if ((Date.now() - this.lastInteraction) / 1000 > minutes * 60 && !this.speech.isSpeaking && !this.currentTurn) void this.sleep();
    }, 30_000);
  }

  // Input ----------------------------------------------------------------------------------------------

  submit(text: string, modality: InputModality, language: DetectedLanguage | null = null, confidence: number | null = null) {
    void this.submitAsync(text, modality, language, confidence);
  }

  private async submitAsync(text: string, modality: InputModality, language: DetectedLanguage | null, confidence: number | null) {
    let clean = text.trim();
    // Files in the input bar travel with the next typed or spoken message.
    const files = modality === 'text' || modality === 'voice' ? this.attachments : [];
    if (!clean && !files.length) return;
    if (!clean) clean = await this.attachmentDefaultRequest(this.currentLanguage === 'ko', files.length);
    if (files.length) { this.attachments = []; this.touch('attachments'); }
    if (modality === 'text' && !files.length) {
      const correction = (await this.core.call<{ value: 'wasForJarvis' | 'notForJarvis' | null }>('addressee.correction', { text: clean })).value;
      if (correction && await this.applyAddresseeCorrection(correction, clean, true)) return;
    }
    InputDiagnostics.note(`Request received (${modality}, ${[...clean].length} characters)`);
    // A typed request empties the field: typing is over, and speech counts again without the name.
    if (modality === 'text' && this.composing) { this.composing = false; clearTimeout(this.composingExpiry); }
    this.lastInteraction = Date.now();
    this.pendingLink = null;
    if (!this.isAwake && modality !== 'voice') this.wake(modality, false);
    // Speech never cancels a typed or clicked request that is still being carried out (the
    // microphone hears keyboard clicks and Kyora itself); it waits its turn. "Stop" interrupts,
    // and so does any speech once the request has run for 20 s.
    const turnAge = (Date.now() - this.turnStarted) / 1000;
    if (modality === 'voice' && !files.length && this.currentTurn && this.currentTurnModality && this.currentTurnModality !== 'voice'
      && !(await this.core.isStopCommand(clean)) && turnAge < 20) {
      this.queuedVoice.push({ text: clean, language, confidence });
      Log.voice.info('Voice input queued behind a typed request');
      return;
    }
    this.cancelCurrentTurn();
    // Show the request at once: input visibly works even while it is being carried out.
    const shown: DetectedLanguage = this.languageMode === 'korean' ? 'ko' : this.languageMode === 'english' ? 'en' : (language ?? await this.detectLanguage(clean));
    this.appendMessage('user', clean, shown, false, files.map((f) => f.name));
    const token = randomUUID();
    this.turnToken = token;
    this.turnStarted = Date.now();
    this.currentTurnModality = modality;
    this.busy = true;
    const started = Date.now();
    const turn = new AbortController();
    this.currentTurn = turn;
    try {
      // Commands only the PC has (pinning the 3D space in the desktop): answered at once.
      const pc = files.length ? null : await this.pcCommands?.(clean, shown);
      if (pc) {
        this.appendMessage('assistant', pc, shown);
        this.speech.speak(pc, shown);
      } else {
        await this.orchestrator.handle(clean, modality, language, confidence, true, files, turn.signal);
      }
    } catch (e: any) {
      if (!turn.signal.aborted) {
        Log.agent.error(`Turn failed: ${e?.stack ?? e}`);
        const ko = this.currentLanguage === 'ko';
        this.appendMessage('assistant', (ko ? '⚠︎ 요청을 처리하지 못했습니다: ' : "⚠︎ I couldn't complete that request: ") + (e?.message ?? e), this.currentLanguage);
        if (this.phase === 'thinking') this.phase = 'listening';
      }
    }
    if (this.turnToken !== token) return;
    this.currentTurn = null;
    this.currentTurnModality = null;
    this.busy = false;
    const secs = ((Date.now() - started) / 1000).toFixed(2);
    Log.agent.info(`Input handled (${modality}) in ${secs}s`);
    InputDiagnostics.note(`Request done (${modality}) in ${secs} s`);
    const next = this.queuedVoice.shift();
    if (next) this.submit(next.text, 'voice', next.language, next.confidence);
  }

  /** Commands that exist only on the PC (the iPad had nothing like them): the reply, or null. */
  pcCommands?: (text: string, language: DetectedLanguage) => Promise<string | null>;

  /** Speech from the microphone: through the voice gate, then like any other input. */
  private async handleHeard(text: string, language: DetectedLanguage, confidence: number) {
    const context = this.voiceContext();
    // "I was talking to you" / "I wasn't talking to you": put right what the last decision got wrong.
    const correction = (await this.core.call<{ value: 'wasForJarvis' | 'notForJarvis' | null }>('addressee.correction', { text })
      .catch(() => ({ value: null }))).value;
    if (correction && await this.applyAddresseeCorrection(correction, text, false)) return;
    const gate = await this.core.gateUtterance(text, confidence, context).catch((e: any) => {
      // Without the gate's answer the words go through (unless Kyora is talking: then the microphone
      // mostly hears Kyora itself). A failing check must not make Kyora deaf.
      Log.voice.error(`Voice gate failed: ${e?.message ?? e}`);
      InputDiagnostics.note('Voice gate failed: ' + String(e?.message ?? e).slice(0, 160));
      return context.jarvisSpeaking ? { accept: false, reason: 'while speaking' } : { accept: true };
    });
    if (!gate.accept) {
      const reason = gate.reason ?? 'dropped';
      Log.voice.info(`Voice gate: dropped (${reason})`);
      InputDiagnostics.note('Speech set aside: ' + reason);
      this.voiceNote = reason;
      this.noteIgnored(text, reason);
      return;
    }
    // While a song plays the microphone hears it too: only take speech meant for Kyora.
    const answersQuestion = this.pendingConfirmation != null && (await this.core.confirmClassify(text).catch(() => null)) !== null;
    if (this.music.isPlaying && !answersQuestion && !context.pushToTalk && !(await this.isMeantForJarvis(text).catch(() => true))) {
      Log.voice.info('Voice gate: dropped (music)');
      InputDiagnostics.note('Speech set aside: music playing');
      this.voiceNote = 'music';
      this.noteIgnored(text, 'music');
      return;
    }
    // Talking to Kyora, or to someone else in the room?
    if (context.pushToTalk) {
      this.addressee.noteDirected(text, language);
      this.addressee.enrollCurrentVoice('push-to-talk');
    } else {
      const verdict = await this.addressee.judge(text, this.addresseeContext(), this.speechStartedAt, this.speechEndedAt).catch((e: any) => {
        // Without a verdict the sentence is taken as meant for Kyora (deaf is worse than eager).
        Log.voice.error(`Addressee judgement failed: ${e?.message ?? e}`);
        InputDiagnostics.note('Addressee judgement failed: ' + String(e?.message ?? e).slice(0, 160));
        return { directed: true, probability: 1, cues: ['unjudged'], features: {}, namedJarvis: false } as AddresseeVerdict;
      });
      this.addressee.noteDecision(verdict, text, language);
      const p = verdict.probability.toFixed(2);
      const cues = verdict.cues.join(',');
      if (!verdict.directed) {
        Log.voice.info(`Addressee: someone else (p=${p}; ${cues})`);
        InputDiagnostics.note(`Speech set aside: for someone else (p=${p}; ${cues})`);
        this.voiceNote = 'someone else';
        this.noteIgnored(text, 'someone else');
        return;
      }
      Log.voice.info(`Addressee: for me (p=${p}; ${cues})`);
    }
    this.recentlyIgnored = null;
    this.lastUtteranceText = text;
    this.lastUtteranceTime = Date.now();
    this.lastHeard = text;
    this.voiceNote = '';
    Log.voice.info('Voice gate: accepted');
    this.submit(text, 'voice', language, confidence);
  }

  /** What is going on around a heard sentence, for deciding whom it was meant for. */
  private addresseeContext() {
    const reply = [...this.messages].reverse().find((m) => m.role === 'assistant')?.text ?? '';
    const end = reply.trim();
    const last = this.addressee.lastAccepted;
    return {
      jarvisSpeaking: this.speech.isSpeaking,
      secondsSinceJarvisSpoke: Math.min(this.speech.secondsSinceSpeechEnded, 1e6),
      lastJarvisReply: reply,
      jarvisAskedQuestion: end.endsWith('?') || end.endsWith('까요') || end.endsWith('까?'),
      pendingConfirmation: this.pendingConfirmation != null,
      lastDirected: last?.text,
      secondsSinceLastDirected: last ? (Date.now() - last.at) / 1000 : undefined,
      secondsSinceWake: this.wokeAt ? (Date.now() - this.wokeAt) / 1000 : 999,
      mediaPlaying: this.music.isPlaying,
    };
  }

  /** "I was talking to you" replays the sentence set aside; "I wasn't talking to you" stops and learns. */
  async applyAddresseeCorrection(correction: 'wasForJarvis' | 'notForJarvis', text: string, typed: boolean): Promise<boolean> {
    const ko = (await this.core.hangulRatio(text)) > 0.2 || this.currentLanguage === 'ko';
    if (correction === 'wasForJarvis') {
      const ignored = await this.addressee.claimLastIgnored();
      if (!ignored) return false;
      Log.voice.info('Addressee: correction — the sentence set aside was for me; carrying it out');
      this.recentlyIgnored = null;
      this.voiceNote = '';
      this.submit(ignored.text, typed ? 'text' : 'voice', ignored.language);
      return true;
    }
    if (!(await this.addressee.disownLastAccepted())) return false;
    Log.voice.info('Addressee: correction — that sentence was not for me');
    this.cancelCurrentTurn();
    const language: DetectedLanguage = ko ? 'ko' : 'en';
    if (typed) this.appendMessage('user', text, language);
    const reply = ko ? '실례했습니다. 끼어들지 않겠습니다.' : 'My apologies, sir. I shall stay out of it.';
    this.appendMessage('assistant', reply, language);
    this.records.logMessage('assistant', reply, language, null);
    this.speech.speak(reply, language);
    return true;
  }

  /** The "for me" button next to speech set aside as someone else's. */
  claimIgnoredSpeech() { void this.applyAddresseeCorrection('wasForJarvis', '', false); }

  async setAddresseeMode(mode: AddresseeMode) {
    await this.addressee.setMode(mode);
    this.addresseeMode = mode;
  }

  setAttention(on: boolean) {
    this.addressee.attentionEnabled = on;
    this.attentionEnabled = on;
    this.addressee.updateAttention(this.isAwake);
  }

  async resetAddresseeLearning() { await this.addressee.resetLearning(); }

  private noteIgnored(text: string, reason: string) {
    // Kyora's own voice is expected and not worth showing.
    if (reason === 'echo' || reason === 'filler' || reason === 'empty') return;
    this.recentlyIgnored = { text, reason };
    if (this.ignoredClear) clearTimeout(this.ignoredClear);
    this.ignoredClear = setTimeout(() => { this.recentlyIgnored = null; }, 8000);
  }

  private voiceContext() {
    return {
      jarvisSpeaking: this.speech.isSpeaking,
      secondsSinceSpeechEnded: Math.min(this.speech.secondsSinceSpeechEnded, 1e6),
      // One text, as the original's recentSpokenText(within: 8): the core reads a String here (a list
      // made every voice-gate call fail, so nothing spoken ever reached Kyora).
      spokenRecently: this.speech.recentSentences(8).join(' '),
      typing: this.composing || (Date.now() - this.lastTypingActivity) / 1000 < 2.5,
      pushToTalk: this.speechInput.pushToTalkActive,
      secondsSinceLastUtterance: this.lastUtteranceTime ? (Date.now() - this.lastUtteranceTime) / 1000 : 1e6,
      lastUtterance: this.lastUtteranceText,
      userInterrupted: (Date.now() - this.lastSpeechInterruption) / 1000 < 4,
    };
  }

  /** The text field gained or lost focus. */
  setTyping(on: boolean) {
    if (this.typing !== on) { this.typing = on; this.updateLattice(); }
    this.expireComposing();
  }

  /** The text in the field changed (also when it is emptied by sending, as SwiftUI's onChange). */
  noteTyping(hasText: boolean) {
    this.lastTypingActivity = Date.now();
    if (this.composing !== hasText) this.composing = hasText;
    this.expireComposing();
  }

  /** While text waits in the field, speech only counts when it names Kyora. On the desktop the field
   *  closes when another window is clicked and is easily hidden behind it, so text left in a closed
   *  field stops counting as typing 20 s after the last key: forgotten text never silences the
   *  microphone. */
  private expireComposing() {
    clearTimeout(this.composingExpiry);
    if (!this.composing || this.typing) return;
    const left = 20_000 - (Date.now() - this.lastTypingActivity);
    this.composingExpiry = setTimeout(() => {
      if (this.typing || !this.composing) return;
      this.composing = false;
      Log.voice.info('Typing: text left in the closed field no longer holds speech back');
    }, Math.max(0, left));
  }

  /** Hold-to-talk: listen while the button is held, then carry out what was said. */
  pushToTalk(down: boolean) {
    if (down) {
      this.userAskedToListen = true;
      if (this.pushToTalkActive) return;
      this.pushToTalkActive = true;
      this.speech.stop();
      this.voiceNote = '';
      if (this.micMuted) this.setMicMuted(false);
      if (!this.isAwake) this.wake('button', false);
      this.speechInput.mode = 'conversation';
      this.speechInput.beginPushToTalk();
    } else {
      if (!this.pushToTalkActive) return;
      this.pushToTalkActive = false;
      this.speechInput.endPushToTalk();
    }
  }

  /** Mic level for the HUD, at most ~10 updates a second. */
  private updateLevel(level: number) {
    const now = Date.now();
    const change = Math.abs(level - this.inputLevel);
    if (!(change > 0.02 && (now - this.lastLevelUpdate > 100 || change > 0.3))) return;
    this.lastLevelUpdate = now;
    this.inputLevel = level;
  }

  /** A microphone or recognition problem: say so in the conversation, with a way to fix it
   *  (`settings`: the microphone's privacy page fixes it). */
  private reportVoiceProblem(message: string, settings = false) {
    this.statusNote = message;
    this.voiceNote = message;
    const now = Date.now();
    const last = this.shownNotes.get(message);
    if (last && now - last < 120_000) return;
    this.shownNotes.set(message, now);
    Log.voice.error('Voice problem shown to the user');
    if (settings || this.voiceState.kind === 'denied') this.offerLink('ms-settings:privacy-microphone', this.currentLanguage === 'ko' ? '설정 열기' : 'Open Settings');
    this.appendMessage('assistant', '⚠︎ ' + message, this.currentLanguage);
  }

  choose(option: SuggestedOption) {
    this.records.markOptionChosen(option.id);
    this.submit(option.utterance, 'button');
  }

  /** Stop speaking and cancel any running generation (barge-in / new command). */
  cancelCurrentTurn() {
    if (this.speech.isSpeaking) {
      this.orchestrator.noteInterruption();
      this.lastSpeechInterruption = Date.now();
    }
    this.speech.stop();
    this.currentTurn?.abort();
    this.currentTurn = null;
    this.currentTurnModality = null;
    this.turnToken = randomUUID();
    this.busy = false;
  }

  private async checkBargeIn(partial: string) {
    if (!this.speech.isSpeaking) return;
    // Only a real interruption ("stop", "Kyora", a clearly different sentence) cuts Kyora off; its
    // own voice coming back through the microphone does not.
    const ptt = this.speechInput.pushToTalkActive;
    if (!(ptt || (this.possibleBargeIn && await this.core.bargeIn(partial, this.voiceContext()).catch(() => false)))) return;
    // Talking to someone else while Kyora speaks ("민수야, 잠깐만…") is not an interruption.
    if (!ptt && !(await this.core.containsBargeInWord(partial))) {
      const verdict = await this.addressee.judge(partial, this.addresseeContext(), this.speechStartedAt, null);
      if (!verdict.directed) return;
    }
    if (!this.speech.isSpeaking) return;
    this.possibleBargeIn = false;
    Log.voice.info('Barge-in: stopped speaking');
    this.cancelCurrentTurn();
    this.phase = 'listening';
  }

  /** Clicking the core: wake up, or (already awake) listen afresh. It never puts Kyora to sleep. */
  coreTapped() {
    if (!this.isAwake) { this.wake('button'); return; }
    this.lastInteraction = Date.now();
    this.speech.stop();
    if (this.micMuted) this.setMicMuted(false); else this.speechInput.ensureListening(true);
    this.voiceNote = '';
    Log.voice.info('Core clicked: listening afresh');
  }

  // Toggles --------------------------------------------------------------------------------------------

  setMicMuted(muted: boolean) {
    if (!muted) this.userAskedToListen = true;
    this.micMuted = muted;
    this.records.setSetting('micMuted', muted ? '1' : '0');
    if (muted) this.speechInput.stop(); else this.speechInput.ensureListening();
    this.emit('presence');
  }

  setVoiceMuted(muted: boolean) {
    this.voiceMuted = muted;
    this.speech.muted = muted;
    if (muted) this.speech.stop();
    this.records.setSetting('voiceMuted', muted ? '1' : '0');
  }

  setSpaceOpen(open: boolean) {
    this.spaceOpen = open;
    if (!open && this.handTrackingEnabled) void this.setHandTracking(false);
  }

  async setHandTracking(on: boolean) {
    this.handTrackingEnabled = on;
    if (on) await this.hands.start(); else this.hands.stop();
    if (on && !this.hands.isRunning) this.handTrackingEnabled = false;
  }

  showPanel(panel: Panel | null) {
    this.activePanel = panel;
    this.updateLattice();
  }

  setLanguageMode(mode: LanguageMode) {
    this.languageMode = mode;
    this.speechInput.languageMode = mode;
    this.records.setSetting('languageMode', mode);
    if (mode === 'korean') this.currentLanguage = 'ko';
    if (mode === 'english') this.currentLanguage = 'en';
  }

  setEnglishVoice(voice: string) {
    this.englishVoice = voice;
    this.speech.englishVoice = voice;
    this.records.setSetting('voice', voice);
    if (this.kokoroStatus.startsWith('Ready')) this.kokoroStatus = `Ready — ${voice}`;
  }

  async adjustSpeechRate(faster: boolean) {
    await this.core.adjustSpeechRate(this.brain, faster);
    this.speech.rate = Math.max(0.7, Math.min(1.35, this.speech.rate + (faster ? 0.1 : -0.1)));
    this.records.setSetting('speechRate', String(Math.round(this.speech.rate * 100) / 100));
  }

  // Messages -------------------------------------------------------------------------------------------

  /** Attach a click-to-open button to Kyora's next reply. */
  offerLink(url: string | null | undefined, title: string) {
    if (!url) return;
    this.pendingLink = { url, title };
  }

  appendMessage(role: Role, text: string, language: DetectedLanguage, streaming = false, attachments: string[] = []): string {
    const m: ChatMessage = { id: randomUUID().toUpperCase(), role, text, language, timestamp: Date.now(), isStreaming: streaming, attachmentNames: attachments };
    if (role === 'assistant' && this.pendingLink) { m.link = this.pendingLink; this.pendingLink = null; }
    this.messages.push(m);
    this.emit('messages', { op: 'append', message: m } satisfies MessageOp);
    if (this.messages.length > 200) {
      const n = this.messages.length - 200;
      this.messages.splice(0, n);
      this.emit('messages', { op: 'trim', count: n } satisfies MessageOp);
    }
    return m.id;
  }

  updateMessage(id: string, text: string, streaming: boolean) {
    const m = this.messages.find((x) => x.id === id);
    if (!m) return;
    m.text = text;
    m.isStreaming = streaming;
    this.emit('messages', { op: 'update', id, text, isStreaming: streaming } satisfies MessageOp);
  }

  // Models ---------------------------------------------------------------------------------------------

  async loadKokoroIfInstalled() {
    const k = this.speechEngines?.kokoro;
    if (!k?.installed) { this.kokoroStatus = 'Not installed (system voice in use)'; return; }
    try {
      if (!k.ready) await k.load();
      this.speech.setKokoroReady(true);
      this.kokoroStatus = `Ready — ${this.englishVoice}`;
    } catch (e: any) {
      this.speech.setKokoroReady(false);
      this.kokoroStatus = `Load failed: ${e?.message ?? e}`;
    }
  }
  /** Set by main: the installable voice engines. */
  speechEngines?: { kokoro?: { installed: boolean; ready: boolean; load(): Promise<void> } };
  /** Set by main: the local AI runtime (language model and speech recogniser servers). */
  runtime?: LocalRuntime;
  /** The longest the main process was late this session, in seconds (the stall monitor). */
  get worstStall() { return StallSampler.worstStall; }

  // Workflows ------------------------------------------------------------------------------------------

  async resumeInterruptedWorkflow(): Promise<boolean> {
    const wf = this.interruptedWorkflow;
    if (!wf) return false;
    this.interruptedWorkflow = null;
    await this.orchestrator.resume(wf);
    return true;
  }

  // Neural lattice (visualisation + background activity) -------------------------------------------------

  /** The lattice runs inside kyora-core on its own thread; this keeps its mode in step with the HUD. */
  private latticeStarted = false;
  private startLatticeLoop() {
    this.latticeStarted = true;
    this.updateLattice();
  }

  /** Typing or speaking: the lattice waits (the screen and the voice come first). */
  updateLattice() {
    if (!this.latticeStarted || !this.brain) return;
    const mode = this.performance.latticeMode(this.activePanel === 'brain', this.typing || this.speech.isSpeaking, DeviceState.body());
    void this.core.setLatticeMode(this.brain, mode).catch(() => {});
  }

  stimulateLattice(ids: string[]) { void this.core.call('lattice.stimulate', { h: this.brain, ids }).catch(() => {}); }

  async saveBrain() {
    try { await this.core.saveBrain(this.brain, JarvisPaths.brain); } catch (e: any) { Log.memory.error(`Brain save failed: ${e?.message ?? e}`); }
    try {
      const state = await this.core.timeState(this.timeEstimator);
      this.records.setSetting('timeEstimator', JSON.stringify(state));
    } catch { /* keep the previous estimates */ }
  }

  /** Core language detection (with the previous language as a tie-breaker). */
  async detectLanguage(text: string): Promise<DetectedLanguage> {
    const cached = this.languageCache.get(text);
    if (cached) return cached;
    const r = await this.core.detect(text, this.currentLanguage);
    let language = r.language;
    if (r.confidence < 0.6) {
      // The iPad refined unsure cases with NaturalLanguage; here: any Hangul at all means Korean.
      language = /[ㄱ-ㆎ가-힣]/.test(text) ? 'ko' : r.language;
    }
    this.languageCache.set(text, language);
    if (this.languageCache.size > 64) this.languageCache.delete(this.languageCache.keys().next().value!);
    return language;
  }

  /** Shut down cleanly: brain, records, services. */
  async shutdown() {
    if (this.listenSupervisor) clearInterval(this.listenSupervisor);
    if (this.idleTimer) clearInterval(this.idleTimer);
    this.cancelCurrentTurn();
    this.speechInput.stop();
    await this.saveBrain();
    this.records.checkpointWAL();
  }

  get buildLabel() { return 'BUILD ' + BUILD; }
}

/** British women's voices of Kokoro (KokoroEngine.britishVoices). */
export const BRITISH_VOICES = ['bf_emma', 'bf_isabella', 'bf_alice', 'bf_lily'];

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

// Observable accessors: reading returns the stored value; assigning marks the key for the HUD.
for (const key of Object.keys(OBSERVED_DEFAULTS) as (keyof Observed)[]) {
  Object.defineProperty(JarvisController.prototype, key, {
    get(this: any) { return this.s[key]; },
    set(this: any, value: unknown) {
      if (this.s[key] === value) return;
      this.s[key] = value;
      this.mark(key);
    },
    configurable: true,
  });
}
