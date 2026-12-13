// Types shared by the main process and the renderers. They mirror the original Swift types
// (Core's Codable shapes travel through kyora-core unchanged).

export type DetectedLanguage = 'ko' | 'en';
export type LanguageMode = 'auto' | 'korean' | 'english';
export type InputModality = 'voice' | 'text' | 'button' | 'shortcut' | 'system';
export type AssistantPhase = 'asleep' | 'listening' | 'thinking' | 'speaking';
export type Panel = 'history' | 'brain' | 'settings' | 'browser' | 'help' | 'onboarding' | 'studio' | 'video';

export type ExplanationKind = 'error' | 'answer' | 'process' | 'timeEstimate';
export interface Explanation { kind: ExplanationKind; text: string }
export interface SuggestedOption { id: string; label: string; utterance: string }
export interface Recommendation { id: string; text: string; utterance?: string | null }

export interface AgentTurnResult {
  reply: string;
  language: DetectedLanguage;
  explanations: Explanation[];
  options: SuggestedOption[];
  recommendations: Recommendation[];
  estimatedSeconds?: number | null;
  artifactPaths: string[];
  success: boolean;
}

export type CommandIntent =
  | 'wake' | 'sleep' | 'stopSpeaking' | 'muteMic' | 'unmuteMic' | 'muteVoice' | 'unmuteVoice'
  | 'help' | 'showHistory' | 'showBrain' | 'openSettings' | 'resumeTask' | 'cancelTask'
  | 'deepThinkOn' | 'deepThinkOff' | 'setVoice' | 'speakFaster' | 'speakSlower' | 'setLanguage' | 'selfCheck'
  | 'open3D' | 'close3D' | 'handTrackingOn' | 'handTrackingOff'
  | 'createObject' | 'generateModel' | 'refineModel' | 'setRenderStyle' | 'cloneObject' | 'deleteObject' | 'selectObject'
  | 'moveObject' | 'scaleObject' | 'rotateObject' | 'colorObject'
  | 'undo' | 'redo' | 'exportModel' | 'saveWallpaper' | 'clearScene' | 'resetCamera'
  | 'playMusic' | 'pauseMusic' | 'resumeMusic' | 'stopMusic' | 'nextTrack'
  | 'openBrowser' | 'webSearch' | 'openURL'
  | 'openApp' | 'flashlightOn' | 'flashlightOff' | 'setBrightness' | 'setVolume'
  | 'batteryStatus' | 'timeQuery' | 'dateQuery' | 'setTimer' | 'setAlarm'
  | 'runShortcut' | 'systemSetting' | 'call' | 'message'
  | 'openStudio' | 'buildProgram'
  | 'makeVideo' | 'refineVideo' | 'openVideoStudio'
  | 'cameraOn' | 'cameraOff' | 'switchCamera' | 'describeScene' | 'screenShareOn' | 'screenShareOff';

export interface Command {
  intent: CommandIntent;
  parameters: Record<string, string>;
  confidence: number;
  text: string;
}

export interface GrammarResult { commands: Command[]; language: DetectedLanguage; confidence: number }

export type StepStatus = 'pending' | 'running' | 'succeeded' | 'failed' | 'skipped';
export type WorkflowStatus = 'planned' | 'running' | 'succeeded' | 'failed' | 'cancelled' | 'interrupted';

/** Dates are Swift's default Codable encoding: seconds since 2001-01-01 (kept opaque here). */
export interface WorkflowStep {
  id: string;
  title: string;
  command?: Command | null;
  instruction?: string | null;
  status: StepStatus;
  resultSummary?: string | null;
  error?: string | null;
  startedAt?: number | null;
  finishedAt?: number | null;
}

export interface Workflow {
  id: string;
  title: string;
  originalRequest: string;
  language: DetectedLanguage;
  createdAt: number;
  steps: WorkflowStep[];
  status: WorkflowStatus;
  estimatedSeconds?: number | null;
}

export interface ChatLink { url: string; title: string }

export interface ChatMessage {
  id: string;
  role: 'user' | 'assistant' | 'system';
  text: string;
  language: DetectedLanguage;
  timestamp: number;
  isStreaming: boolean;
  link?: ChatLink;
  attachmentNames: string[];
  /** Restored from an earlier session (shown dimmed above the new conversation). */
  restored?: boolean;
}

export type VoiceState =
  | { kind: 'off' } | { kind: 'starting' } | { kind: 'listening' } | { kind: 'denied' }
  | { kind: 'failed'; message: string }
  /** PC: the recogniser (whisper) is not installed, loading or restarting; it says so in both languages. */
  | { kind: 'unavailable'; ko: string; en: string };

export interface IgnoredSpeech { text: string; reason: string }

export type AddresseeMode = 'smart' | 'nameOnly' | 'everything';

export interface AttachmentChip {
  id: string;
  name: string;
  size: number;
  category: string;
  state: 'reading' | 'ready' | 'failed';
  note?: string;
}

/** One file of the first-boot download (an engine or a model). */
export interface DownloadItem {
  id: string;
  label: string;
  /** The label in Korean (the card follows the conversation's language). */
  labelKo?: string;
  received: number;
  total: number;
  state: 'waiting' | 'downloading' | 'verifying' | 'done' | 'failed' | 'skipped';
  error?: string;
}

/** The first-boot download of the AI engines and models (the onboarding card shows it). */
export interface SetupState {
  running: boolean;
  done: boolean;
  items: DownloadItem[];
  bytesPerSecond: number;
  secondsLeft: number | null;
  error: string | null;
}

/** Everything the HUD shows: the observable state of the original JarvisController. */
export interface ControllerState {
  phase: AssistantPhase;
  micMuted: boolean;
  voiceMuted: boolean;
  handTrackingEnabled: boolean;
  spaceOpen: boolean;
  activePanel: Panel | null;
  messages: ChatMessage[];
  partialTranscript: string;
  inputLevel: number;
  lastTurn: AgentTurnResult | null;
  currentWorkflow: Workflow | null;
  deepThinkEnabled: boolean;
  deepThinkAvailable: boolean;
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
  attachments: AttachmentChip[];
  hudPaused: boolean;
  speaking: boolean;
  /** Language model status for the settings panel and the status line. */
  llmStatus: string;
  /** Wallpaper attachment mode (desktop, fallback window…). */
  desktopMode: string;
  /** The brain's control score (the status bar's CTRL %). */
  controlScore: number;
  /** The song playing on the web player (the mini player and the status bar). */
  nowPlaying: string | null;
  musicPlaying: boolean;
  /** Live camera vision and screen sharing (the vision window). */
  visionOn: boolean;
  screenSharing: boolean;
  visionCaption: string;
  visionStatus: string;
  screenStatus: string;
  /** The camera looks through the back (a world-facing or external) camera. */
  visionBack: boolean;
  /** The camera card shows only its caption (VisionWindow's chevron). */
  visionCollapsed: boolean;
  /** The camera the camera card previews (a media device id; null while none is open). */
  visionCamera: string | null;
  /** What the shared screen shows, in a sentence (the screen card). */
  screenCaption: string;
  /** The first-boot download (null until it is needed). */
  setup: SetupState | null;
  /** The 3D space sits in the desktop's HUD (pinned) instead of floating above other apps. */
  spacePinned: boolean;
  /** How objects are drawn (RenderStyle): real materials for designs ("auto"), holograms, or real materials. */
  renderStyle: 'auto' | 'hologram' | 'solid';
  /** The 3D space is on screen (from its entrance until its exit has finished). */
  spaceShown: boolean;
}

export const BUILD = '2026.12.06-b';

// The records the history panel lists (RecordKeeper's MessageRecord, RunRecord, ArtifactRecord, Stats).
// Times are seconds since 1970, as in the original database.
export interface MessageRecord { id: string; timestamp: number; role: string; text: string; language: string; runID?: string | null }
export interface RunRecord { id: string; title: string; status: string; action: string; start: number; end?: number | null; estimated?: number | null; actual?: number | null; error?: string | null }
export interface ArtifactRecord { id: string; path: string; type: string; size: number; timestamp: number; description: string }
export interface RecordStats { commands: number; runs: number; messages: number; explanations: number; artifacts: number }
