// IPC contract between the main process and the renderers (HUD, overlays, projection).
// Channel names are shared so both sides stay in step.
import type { ArtifactRecord, ControllerState, ChatMessage, Explanation, MessageRecord, RecordStats, RunRecord } from './types';
import type { MeshBuffers, SceneDocumentJSON, Vec3 } from './space';
import type { VideoAction, VideoPageCommand, VideoPageEvent, VideoView } from './video';
import type { FrameAnalysis, HandGestureEvent, Point2, SeenHand } from './vision';

export const IPC = {
  /** renderer → main (invoke): the core host's build and protocol info. */
  coreInfo: 'core:info',
  /** renderer → main (send): the renderer finished its first paint. */
  rendererReady: 'renderer:ready',

  /** renderer → main (invoke): the controller's whole state. */
  state: 'kyora:state',
  /** main → renderer: changed fields of the controller's state. */
  statePatch: 'kyora:state-patch',
  /** main → renderer: a change to the conversation (MessageOp). */
  messages: 'kyora:messages',
  /** renderer → main (invoke): a user action ({ name, args }), see ACTIONS. */
  act: 'kyora:act',
  /** main → renderer: lattice statistics and a sample of spikes (the brain panel). */
  latticeTick: 'kyora:lattice-tick',

  /** main → renderer: microphone and playback commands (AudioCommand). */
  audioCommand: 'audio:command',
  /** renderer → main: the answer to a microphone command ({ id, ok, error?, kind? }). */
  audioMicResult: 'audio:mic-result',
  /** renderer → main: one block of microphone audio, 16 kHz mono Float32. */
  audioBlock: 'audio:block',
  /** renderer → main: playback started or drained ({ playing, generation }). */
  audioPlayback: 'audio:playback',
  /** renderer → main: the renderer's audio engine is running (it accepts audio commands). */
  audioReady: 'audio:ready',

  /** renderer → main (invoke) and main → renderer: where the HUD lays itself out (HudLayout). */
  layout: 'hud:layout',
  /** HUD → main: open the input overlay over the chat's text field ({ x, y, width, height, draft }). */
  requestInput: 'hud:request-input',
  /** input overlay → main: the overlay's text changed / was sent / was closed. */
  overlayInput: 'overlay:input',
  /** main → input overlay: the draft and theme to show when it opens. */
  overlayOpen: 'overlay:open',
  /** main → HUD: the input overlay opened or closed ({ open, draft }). */
  overlayState: 'hud:overlay-state',
  /** HUD → main: where the text field is now (the overlay follows it). */
  inputRect: 'hud:input-rect',
  /** main → HUD: show the screen-check marker (attaching to the desktop). */
  probe: 'hud:probe',
  /** main → HUD: what the input overlay did over one of the HUD's other fields (FieldEvent). */
  fieldInput: 'hud:field-input',
  /** renderer → main (invoke): the records the history panel shows (RecordsRequest). */
  records: 'kyora:records',
  /** renderer → main (invoke): the settings panel's values, and changes to them (SettingsRequest → SettingsInfo). */
  settings: 'kyora:settings',
  /** renderer → main (invoke): the brain panel's point cloud ('cloud') or the brain's numbers ('stats'). */
  brain: 'kyora:brain',
  /** renderer → main (invoke): the input check's live values and its actions (InputCheckRequest → InputCheckInfo). */
  inputCheck: 'kyora:input-check',
  /** renderer → main (invoke): the browser panel's navigation (BrowserRequest → BrowserState). */
  browser: 'kyora:browser',
  /** HUD → main: where the browser panel shows the page (window CSS px), or null when it does not. */
  browserRect: 'browser:rect',
  /** main → HUD: the page's address, title and loading progress changed (BrowserState). */
  browserState: 'browser:state',
  /** renderer → main (invoke): the Kyora keyboard's typing, through the original Hangul composer (KeyboardRequest). */
  keyboard: 'kyora:keyboard',
  /** main → the 3D space's page: the scene document to show (SpaceShow). */
  spaceShow: 'space:show',
  /** main → the 3D space's page: reset the camera, change the style, take a snapshot, enter or leave (SpaceCommand). */
  spaceCommand: 'space:command',
  /** the 3D space's page → main (invoke): a mesh from the core's MeshGenerator. */
  spaceMesh: 'space:mesh',
  /** the 3D space's page → main (invoke): a manipulation (SpaceAct). */
  spaceAct: 'space:act',
  /** the 3D space's page → main: the camera's azimuth, a snapshot, where it takes the pointer (SpaceReport). */
  spaceReport: 'space:report',
  /** main → the camera's page (a hidden window): open or close the camera, hands on or off (VisionControl). */
  visionControl: 'vision:control',
  /** the camera's page → main: the answer to a VisionControl (VisionReply). */
  visionReply: 'vision:reply',
  /** the camera's page → main: the hands of one camera frame while hand tracking runs (VisionHands). */
  visionHands: 'vision:hands',
  /** the camera's page → main: a look at the camera while live vision runs (VisionScene). */
  visionScene: 'vision:scene',
  /** the camera's page → main: where the nearest face looks, while the "look at me" cue runs (VisionAttention). */
  visionAttention: 'vision:attention',
  /** HUD → main (invoke): the studio panel's actions (StudioRequest); answers the StudioView. */
  studio: 'studio:act',
  /** main → HUD: the studio changed (StudioView). */
  studioState: 'studio:state',
  /** HUD → main: where the studio's preview shows (window CSS px), or null when it does not. */
  studioPreviewRect: 'studio:preview-rect',
  /** HUD → main (invoke): the video studio panel's actions (VideoAction); answers the VideoView. */
  video: 'video:act',
  /** main → HUD: the video studio changed (VideoView). */
  videoState: 'video:state',
  /** main → the video page: start a job, a frame, finish, cancel, pictures (VideoPageCommand). */
  videoCommand: 'video:command',
  /** the video page → main: encoded pieces, copies, progress (VideoPageEvent). */
  videoEvent: 'video:event',
  /** floating window → main: the pointer is over its button (it takes clicks) or not (they pass through). */
  floatHit: 'float:hit',
  /** floating window → main: it is being dragged ({ phase, dx, dy } from where the drag began). */
  floatDrag: 'float:drag',
  /** floating hologram → main: its × was clicked (away until the next wake). */
  floatClose: 'float:close',
} as const;

/** The HUD's layout: the work area inside the window (the taskbar's side is inset). */
export interface HudLayout { insets: { top: number; right: number; bottom: number; left: number } }

/** How a field draws its text, so the overlay over it draws the same. */
export interface FieldLook { fontSize: number; padX: number; padY: number; mono?: boolean }

/** Where one of the HUD's text fields is (window coordinates, CSS pixels) and what it holds. `field` is
 *  'chat' (the conversation's field, the default) or another field's id ('history-search', …). */
export interface InputRequest {
  x: number; y: number; width: number; height: number; draft: string;
  field?: string; placeholder?: string; look?: FieldLook;
}

/** The overlay over a field other than the chat's: its text changed, Return was pressed, it closed. */
export interface FieldEvent { field: string; kind: 'change' | 'send' | 'close'; text: string }

/** What the history panel asks for. */
export type RecordsRequest =
  | { kind: 'list'; search?: string }
  | { kind: 'explanations'; runID: string }
  | { kind: 'export' }
  | { kind: 'reveal'; path: string };
export interface RecordsList { messages: MessageRecord[]; runs: RunRecord[]; artifacts: ArtifactRecord[]; stats: RecordStats }

/** What the settings panel shows beyond the controller's state. */
export interface SettingsInfo {
  /** Return to standby this many minutes after a conversation (0: never). */
  idleMinutes: number;
  /** The floating hologram outside the HUD (the iPad's picture in picture). */
  pipEnabled: boolean;
  /** Echo cancellation on the microphone (the original's voice processing). */
  echoCancellation: boolean;
  /** Kyora starts when Windows does (it is installed: false in a development run). */
  startsWithWindows: boolean;
  installed: boolean;
  /** The smaller language model (Qwen3.5-4B) instead of the 9B. */
  ecoModel: boolean;
  /** The Windows voices Kyora would use ("Microsoft Heami"; null: none installed). */
  koreanVoice: string | null;
  englishFallbackVoice: string | null;
  kokoroInstalled: boolean;
  /** Whom Kyora answers: the learned voice and the corrections so far. */
  addresseeVoice: string;
  corrections: number;
  languageModel: { model: string | null; backend: string; status: string; ready: boolean; tokensPerSecond: number };
  recogniser: { model: string | null; label: string; status: string; ready: boolean };
  deepThinkInstalled: boolean;
  deepThinkStatus: string;
  /** The last coding benchmark measured on this PC, if any. */
  coding: CodingRun | null;
  codingMessage: string;
  /** A measurement running now: tasks done of the total. */
  codingProgress: { done: number; total: number } | null;
}

/** The brain panel's cloud (brain.cloud): positions x, y, z per point, each point's system. */
export interface BrainCloudInfo {
  systems: { name: string; korean: string; neurons: string }[];
  positions: Float32Array;
  systemOf: Uint8Array;
  count: number;
  logicalSynapses: string;
  totalNeurons: string;
}

/** The brain's numbers beside the cloud (brain.stats). */
export interface BrainNumbers {
  controlScore: number; decisionsMade: number; coreNeurons: number; coreSynapses: number; plasticity: number;
  modulators: { dopamine: number; acetylcholine: number; noradrenaline: number; serotonin: number };
}

/** A lattice tick as the brain panel uses it. */
export interface LatticeTick {
  spikes: number; synapticEvents: number; activity: Record<string, number>; events: number; milliseconds: number;
  hits?: number[]; spikePositions?: number[];
}

/** What the input check shows (Hologram/InputCheckView.swift): one value per row, the latest events. */
export interface InputCheckInfo {
  build: string;
  rows: { key: string; ko: string; en: string; value: string }[];
  events: { stamp: string; text: string }[];
  startup: { previousFailure: string | null; disabled: string[] };
  /** The Kyora keyboard: 'auto' (when the system keyboard can't be used), 'always' or 'off'. */
  keyboardMode: 'auto' | 'always' | 'off';
  copied: boolean;
}

export type InputCheckRequest =
  | { kind: 'get' }
  | { kind: 'send'; text: string }
  | { kind: 'listen' }
  | { kind: 'switchRecogniser' }
  | { kind: 'copy' }
  | { kind: 'privacy' }
  | { kind: 'enable'; step: string }
  | { kind: 'keyboard'; mode: 'auto' | 'always' | 'off' };

/** The 3D space: what to show, and how. */
export interface SpaceShow {
  document: SceneDocumentJSON;
  style: 'auto' | 'hologram' | 'solid';
  /** Objects to rebuild ('*' for all), objects that just appeared (each in a burst of particles), frame them all. */
  rebuild?: string[];
  spawned?: string[];
  frame?: boolean;
}
export type SpaceCommand =
  | { op: 'resetCamera' }
  | { op: 'style'; style: 'auto' | 'hologram' | 'solid' }
  | { op: 'snapshot'; id: number }
  /** The objects as a binary glTF (GLB), for the export. */
  | { op: 'glb'; id: number }
  /** The projection rises out of the wallpaper's core (from where it is on the screen, CSS px of this page), or sinks back into it. */
  | { op: 'enter'; from?: { x: number; y: number } }
  | { op: 'exit'; to?: { x: number; y: number } }
  /** Where the space is shown: floating above other apps, or pinned in the desktop's HUD. */
  | { op: 'mode'; mode: 'overlay' | 'pinned' }
  /** Hand tracking: what the hands did in one camera frame (the Core's gestures, in order). */
  | { op: 'hands'; events: HandGestureEvent[] }
  /** Hand tracking: the fingertip dots (0…1 of the space, mirrored); `on` false when tracking stops. */
  | { op: 'handOverlay'; points: Point2[]; on: boolean };
export type SpaceAct =
  | { op: 'select'; id: string | null }
  | { op: 'begin' }
  | { op: 'drag'; id: string; position: Vec3 }
  | { op: 'end' }
  | { op: 'scaleBy'; id: string; factor: number }
  | { op: 'rotateBy'; id: string; degrees: number }
  /** Two hands: the scale and the turn from where the gesture began (SceneController.twoHandGesture). */
  | { op: 'scaleTo'; id: string; scale: Vec3 }
  | { op: 'rotationY'; id: string; degrees: number }
  | { op: 'context'; id: string; action: string }
  | { op: 'close' };
export type SpaceReport =
  | { azimuth: number }
  | { snapshot: number; dataURL: string | null }
  | { glb: number; base64: string | null }
  /** Where the page takes the pointer: a coarse grid of cells (1 = take), row by row. */
  | { mask: { cols: number; rows: number; cells: string } }
  | { entered: boolean }
  | { exited: boolean }
  /** The space's page is up and can be shown things. */
  | { ready: true };

/** The browser panel (BrowserPanel): the agent's page. */
export interface BrowserState { url: string; title: string; loading: boolean; progress: number }
export type BrowserRequest = { op: 'state' } | { op: 'go'; text: string } | { op: 'back' } | { op: 'forward' } | { op: 'reload' };

/** The studio panel (StudioPanel.swift): workspace slots, requests, the terminal, files and the preview. */
export interface StudioView {
  workspaces: { id: string; name: string; pending: number }[];
  activeID: string | null;
  product: { title: string; kind: string; version: number } | null;
  requests: { id: string; text: string; status: 'queued' | 'running' | 'done' | 'failed' | 'cancelled'; summary: string | null; checks: string[] }[];
  lines: { id: number; text: string; kind: 'input' | 'output' | 'error' | 'info' }[];
  files: string[];
  busy: boolean;
  /** The web product in the preview tab (its file name), and how many times it was (re)loaded. */
  preview: string | null;
  previewReload: number;
  /** A link for devices on the same Wi-Fi, and its QR code (PNG data URL). */
  shareLink: string | null;
  shareQR: string | null;
  delivery: string | null;
  agentAvailable: boolean;
}
export type StudioRequest =
  | { op: 'state' }
  | { op: 'request'; text: string }
  | { op: 'run'; line: string }
  | { op: 'select'; id: string }
  | { op: 'new' }
  | { op: 'rename'; id: string; name: string }
  | { op: 'delete'; id: string }
  | { op: 'deliver'; format: 'zip' | 'exe' | 'app' | 'html' | 'sh' }
  /** Pick a file to bring into the workspace (the system's open dialog). */
  | { op: 'import' }
  /** Show the delivered file in the Explorer (to save or send it). */
  | { op: 'reveal' }
  | { op: 'reloadPreview' }
  | { op: 'copyLink' }
  | { op: 'openLink' }
  /** A file in the files tab: a page opens in the preview, anything else is described in the terminal. */
  | { op: 'openFile'; path: string };

/** The camera's page (a hidden window that owns the webcam and runs the hand model on the GPU). */
export type VisionControl =
  /** Open the camera on that side (or keep it open) with the hand model on or off. */
  | { id: number; op: 'open'; position: 'front' | 'back'; hands: boolean }
  | { id: number; op: 'hands'; on: boolean }
  | { id: number; op: 'close' }
  /** The newest camera frame as a JPEG data URL. */
  | { id: number; op: 'jpeg' }
  /** While live vision runs: a look at the camera every 1.5 s (VisionScene), or not. */
  | { id: number; op: 'scene'; on: boolean }
  /** A look at the next camera frame now (answered with its analysis and JPEG). */
  | { id: number; op: 'sceneNow' }
  /** A look at a picture (a screen capture, an attached photo): its encoded bytes. */
  | { id: number; op: 'analyze'; bytes: Uint8Array; type: string }
  /** The "look at me" cue: where the nearest face looks, five times a second (VisionAttention), or not. */
  | { id: number; op: 'attention'; on: boolean }
  /** An attached PDF: its page count and the text of its first `maxPages` pages (pdf.js). */
  | { id: number; op: 'pdfText'; bytes: Uint8Array; maxPages: number }
  /** An attached scan: its first `pages` pages drawn as PNG data URLs (to be read by the text reader). */
  | { id: number; op: 'pdfRender'; bytes: Uint8Array; pages: number };
export interface VisionReply {
  id: number;
  ok: boolean;
  /** Why not: the camera is refused (Windows privacy settings), there is none (on that side), the hand
   *  model is not downloaded yet, or something else failed (`message`). */
  error?: 'denied' | 'no-camera' | 'no-model' | 'failed';
  message?: string;
  jpeg?: string | null;
  /** The camera's label, for the log, and its media device id (for the camera card's preview). */
  camera?: string;
  deviceId?: string;
  /** sceneNow, analyze: what the models found. */
  analysis?: FrameAnalysis;
  /** pdfText: the page count and each page's text (null where a page could not be read). */
  pdf?: { pageCount: number; pages: (string | null)[] };
  /** pdfRender: the pages drawn. */
  renders?: string[];
}
/** A look at the camera while live vision runs: what the models found and the frame as a JPEG. */
export interface VisionScene { analysis: FrameAnalysis; jpeg: string | null }
/** The largest face in view (yaw and pitch in radians, its width a fraction of the picture's), or none. */
export interface VisionAttention { face: { yaw: number; pitch: number; width: number } | null }
/** The hands of one camera frame (time in seconds, as the frame was taken). */
export interface VisionHands { hands: SeenHand[]; time: number }

/** The Kyora keyboard's requests: a key into a text, a paste, a backspace, the end of a syllable, a layout's rows, the mode. */
export type KeyboardRequest =
  | { op: 'type'; key: string; text: string }
  | { op: 'paste'; text: string }
  | { op: 'backspace'; text: string }
  | { op: 'end' }
  | { op: 'rows'; layout: 'korean' | 'english' | 'symbols'; shifted: boolean }
  | { op: 'mode' };

/** One measurement of the coding benchmark (Studio/CodingStats.swift). */
export interface CodingRun {
  date: number; engine: string; passed: number; total: number; firstTry: number;
  tiers: { tier: 'easy' | 'medium' | 'hard'; passed: number; total: number }[];
}

export type SettingsRequest =
  | { kind: 'get' }
  | { kind: 'set'; key: 'idleMinutes'; value: number }
  | { kind: 'set'; key: 'pipEnabled' | 'echoCancellation' | 'startsWithWindows' | 'ecoModel' | 'deepThink'; value: boolean }
  | { kind: 'restartListening' }
  | { kind: 'measureCoding' }
  | { kind: 'voiceSample'; voice: string }
  | { kind: 'open'; target: 'microphone' | 'camera' | 'voices' };
/** The screen check's squares: where (fractions of the HUD) and how big (CSS pixels). */
export interface ProbeState { on: boolean; spots?: { x: number; y: number }[]; size?: number }

export type OverlayEvent = { kind: 'change' | 'send' | 'close'; text: string; field?: string };

/** What the overlay shows when it opens. */
export interface OverlayOpen { draft: string; korean: boolean; field: string; placeholder?: string; look?: FieldLook }

export interface CoreInfo {
  build: string;
  protocolVersion: number;
  totalNeurons: string;
  appVersion: string;
  platform: string;
}

/** A change to the conversation (the controller's MessageOp). */
export type MessageOp =
  | { op: 'append'; message: ChatMessage }
  | { op: 'update'; id: string; text: string; isStreaming: boolean }
  | { op: 'trim'; count: number }
  | { op: 'reset'; messages: ChatMessage[] };

/** User actions the HUD may ask for (each maps to one controller method in main). */
export const ACTIONS = [
  'submit', 'setTyping', 'noteTyping', 'pushToTalk', 'wake', 'sleep', 'emergencyWake', 'coreTapped', 'listenNow',
  'setMicMuted', 'setVoiceMuted', 'showPanel', 'setSpaceOpen', 'setHandTracking', 'setLanguageMode', 'setEnglishVoice',
  'choose', 'answerConfirmation', 'cancelCurrentTurn', 'attach', 'removeAttachment', 'claimIgnoredSpeech',
  'setAddresseeMode', 'setAttention', 'resetAddresseeLearning', 'completeOnboarding', 'resumeInterruptedWorkflow',
  'enableStartupStep', 'closeInputCheck', 'openInputCheck', 'openLink', 'openPrivacySettings', 'pasteClipboard',
  'attachCameraPhoto', 'musicPlayPause', 'musicNext', 'checkPermissions', 'startSetup', 'bringToFront',
  'switchCamera', 'collapseVision', 'stopVision', 'stopScreenShare',
] as const;
export type ActionName = typeof ACTIONS[number];

/** Microphone and playback commands for the renderer's audio engine. */
export type AudioCommand =
  | { op: 'micStart' | 'micRestart'; id: number; echoCancellation: boolean }
  | { op: 'micStop' }
  | { op: 'play'; samples: Float32Array; sampleRate: number; generation: number }
  | { op: 'stop' };

export interface MicResult { id: number; ok: boolean; error?: string; kind?: 'denied' | 'noDevice' | 'other'; echoCancellation?: boolean }
export interface PlaybackState { playing: boolean; generation: number }

/** What the preload exposes as `window.kyora`. */
export interface KyoraBridge {
  coreInfo(): Promise<CoreInfo>;
  rendererReady(info: { view: string }): void;
  state(): Promise<ControllerState>;
  onState(listener: (patch: Partial<ControllerState>) => void): () => void;
  onMessages(listener: (op: MessageOp) => void): () => void;
  onLatticeTick(listener: (tick: unknown) => void): () => void;
  act(name: ActionName, ...args: unknown[]): Promise<unknown>;
  /** The file system path of a dropped or pasted file (for attachments). */
  pathForFile(file: File): string;
  layout(): Promise<HudLayout>;
  onLayout(listener: (layout: HudLayout) => void): () => void;
  /** Open the input overlay over one of the HUD's text fields (the HUD on the desktop cannot take keys). */
  requestInput(request: InputRequest): void;
  reportInputRect(rect: Omit<InputRequest, 'draft'>): void;
  onOverlayState(listener: (state: { open: boolean; draft: string; field: string }) => void): () => void;
  onFieldInput(listener: (event: FieldEvent) => void): () => void;
  records(request: { kind: 'list'; search?: string }): Promise<RecordsList>;
  records(request: { kind: 'explanations'; runID: string }): Promise<Explanation[]>;
  records(request: { kind: 'export' }): Promise<string | null>;
  records(request: { kind: 'reveal'; path: string }): Promise<boolean>;
  settings(request: SettingsRequest): Promise<SettingsInfo>;
  brain(request: { kind: 'cloud' }): Promise<BrainCloudInfo>;
  brain(request: { kind: 'stats' }): Promise<BrainNumbers | null>;
  inputCheck(request: InputCheckRequest): Promise<InputCheckInfo>;
  keyboard(request: { op: 'type'; key: string; text: string } | { op: 'paste'; text: string } | { op: 'backspace'; text: string }): Promise<string>;
  keyboard(request: { op: 'end' }): Promise<void>;
  keyboard(request: { op: 'rows'; layout: 'korean' | 'english' | 'symbols'; shifted: boolean }): Promise<string[][]>;
  keyboard(request: { op: 'mode' }): Promise<'auto' | 'always' | 'off'>;
  browser(request: BrowserRequest): Promise<BrowserState>;
  browserRect(rect: { x: number; y: number; width: number; height: number } | null): void;
  onBrowserState(listener: (state: BrowserState) => void): () => void;
  /** The 3D space's page. */
  space: {
    onShow(listener: (show: SpaceShow) => void): () => void;
    onCommand(listener: (command: SpaceCommand) => void): () => void;
    mesh(shape: string, size: Vec3, param: number): Promise<MeshBuffers>;
    act(act: SpaceAct): Promise<unknown>;
    report(report: SpaceReport): void;
  };
  /** The studio panel. */
  studio(request: StudioRequest): Promise<StudioView>;
  studioPreviewRect(rect: { x: number; y: number; width: number; height: number } | null): void;
  onStudioState(listener: (view: StudioView) => void): () => void;
  /** The video studio panel. */
  video(action: VideoAction): Promise<VideoView>;
  onVideoState(listener: (view: VideoView) => void): () => void;
  /** The video studio's hidden page. */
  videoPage: {
    onCommand(listener: (command: VideoPageCommand) => void): () => void;
    send(event: VideoPageEvent): void;
  };
  /** The camera's page. */
  vision: {
    onControl(listener: (control: VisionControl) => void): () => void;
    reply(reply: VisionReply): void;
    hands(hands: VisionHands): void;
    scene(scene: VisionScene): void;
    attention(attention: VisionAttention): void;
  };
  /** The floating windows (the wake button, the hologram tile). */
  float: {
    hit(inside: boolean): void;
    drag(phase: 'start' | 'move' | 'end', dx: number, dy: number): void;
    close(): void;
  };
  /** The screen-check marker (shown for a moment while Kyora attaches to the desktop). */
  onProbe(listener: (state: ProbeState) => void): () => void;
  overlay: {
    onOpen(listener: (state: OverlayOpen) => void): () => void;
    send(event: OverlayEvent): void;
  };
  audio: {
    ready(): void;
    onCommand(listener: (command: AudioCommand) => void): () => void;
    micResult(result: MicResult): void;
    block(samples: Float32Array): void;
    playback(state: PlaybackState): void;
  };
}
