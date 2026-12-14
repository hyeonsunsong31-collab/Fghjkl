// Kyora main process: starts the original Core (kyora-core), the records, the local AI runtime and
// every service, builds the controller (the iPad's JarvisController) and connects it to the HUD.
//
//   electron out             normal start
//   electron out --smoke     start everything, run one command end to end, print a JSON line, exit
import { app, clipboard, desktopCapturer, ipcMain, nativeImage, net, powerMonitor, screen, session, shell, type BrowserWindow } from 'electron';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFile } from 'node:child_process';
import { KyoraCore } from './core/KyoraCore';
import { CoreAPI } from './core/CoreAPI';
import { coreExe, installRoot, JarvisPaths, modelsDir, newInboxFolder, programRoot, repoRoot } from './paths';
import { IPC, ACTIONS, type ActionName, type CoreInfo, type KeyboardRequest } from '../shared/ipc';
import type { DetectedLanguage } from '../shared/types';
import { RecordKeeper } from './memory/RecordKeeper';
import { serveRecords } from './memory/recordsIPC';
import { serveSettings } from './support/settingsIPC';
import { keyboardMode, serveInputCheck } from './support/inputCheckIPC';
import { FloatingWindows } from './windows/FloatingWindows';
import { serveBrowser } from './tools/browserIPC';
import { ProjectionHost } from './windows/Projection';
import { hasNvidiaGPU, ModelManager } from './runtime/ModelManager';
import { FirstBoot, type Manifest } from './setup/FirstBoot';
import { PerformanceProfile } from './support/PerformanceProfile';
import { LocalLLMEngine, generateStructured } from './llm/LocalLLMEngine';
import { modelSpecInstructions, modelSpecSchema } from './llm/schemas';
import { DeepThinkEngine } from './llm/DeepThinkEngine';
import { FallbackEngine } from './llm/FallbackEngine';
import { SpeechOutputService } from './voice/SpeechOutputService';
import { KokoroEngine } from './voice/KokoroEngine';
import { KokoroProcess } from './voice/KokoroProcess';
import { SystemVoice } from './voice/SystemVoice';
import { Defaults } from './support/Defaults';
import { SpeechInputService } from './voice/SpeechInputService';
import { SileroVAD } from './voice/SileroVAD';
import { AddresseeService } from './voice/AddresseeService';
import { RendererAudioBridge } from './audio/RendererAudio';
import { SceneController } from './space/SceneController';
import { HandTrackingService } from './space/HandTrackingService';
import { CameraVisionService } from './vision/CameraVisionService';
import { ScreenShareService } from './vision/ScreenShareService';
import { VisionHub } from './vision/VisionHub';
import { VisionAnalyzer } from './vision/VisionAnalyzer';
import { OcrProcess } from './vision/OcrProcess';
import { AttentionService } from './vision/AttentionService';
import { mediaDuration, mediaFrame, mediaSamples } from './platform/Media';
import { WebAgent } from './tools/WebAgent';
import { MusicService } from './tools/MusicService';
import { PersonalDataTools } from './tools/PersonalDataTools';
import { StudioController } from './studio/StudioController';
import { CodeAgent } from './studio/CodeAgent';
import { CodingStats } from './studio/CodingStats';
import { serveStudio } from './studio/studioIPC';
import { VideoStudio } from './video/VideoStudio';
import { VideoPageHost } from './video/VideoPageHost';
import { fetchBytes } from './video/VideoMediaFetcher';
import { serveVideo } from './video/videoIPC';
import { videoCheck } from './video/videoCheck';
import { ImageProcess } from './image/ImageProcess';
import { illustrationPrompt } from './image/prompts';
import { startBackgroundTasks } from './support/BackgroundTasks';
import { mediaTool } from './platform/Media';
import { JarvisController } from './agent/JarvisController';
import { ToolRegistry } from './tools/ToolRegistry';
import { AppCatalog } from './tools/AppCatalog';
import { DeviceControls } from './tools/DeviceControls';
import { AttachmentReader } from './chat/Attachments';
import { DesktopHelper } from './platform/DesktopHelper';
import { DeviceState, type PowerStatus } from './support/DeviceState';
import { StallSampler } from './support/StallSampler';
import { CrashLog } from './support/CrashLog';
import { StartupGuard } from './support/StartupGuard';
import { Log, flushLogs, setLogDirectory } from './support/log';
import { privacyAccess } from './platform/Privacy';
import { DesktopWindows } from './windows/DesktopWindows';
import { installShell } from './windows/Shell';
import { linkIn, openLink } from './windows/links';
import { registerAppScheme, serveAppScheme } from './support/appProtocol';

const smoke = process.argv.includes('--smoke');
/** CI on Windows: attach to the real desktop, check a click on the bare desktop reaches the core, exit. */
const desktopCheck = process.argv.includes('--desktop-check');
/** --setup-check: the first-boot download of KYORA_MANIFEST, then each engine it brought is run once (CI). */
const setupCheck = process.argv.includes('--setup-check');
/** --talk-check: the whole conversation path with the installed engines and models: a typed question is
 *  answered by the language model, Kokoro speaks, and whisper hears Kokoro (CI, any PC). */
const talkCheck = process.argv.includes('--talk-check');
const windowed = process.argv.includes('--windowed') || process.env.KYORA_WINDOWED === '1';
const version = process.env.KYORA_VERSION ?? '0';

// The wallpaper window sits behind other windows by design: Chromium must not treat it as hidden
// (no throttling, no paused animation frames). Kyora's voice plays without a click first, and the
// HUD renders on the fast GPU of a laptop with two (NVIDIA Optimus).
app.commandLine.appendSwitch('disable-features', 'CalculateNativeWinOcclusion');
app.commandLine.appendSwitch('autoplay-policy', 'no-user-gesture-required');
app.commandLine.appendSwitch('force_high_performance_gpu');
// Where the GPU cannot draw WebGL (no driver, a blocklisted one), the 3D space is drawn in software rather than not at all.
app.commandLine.appendSwitch('enable-unsafe-swiftshader');
// kyora-app://: where the pages fetch the camera's hand model and the 3D text's font from.
registerAppScheme();

if (smoke || desktopCheck || talkCheck) {
  // The smoke test types its command: no microphone, no onboarding, awake from the start.
  process.env.KYORA_NO_MIC = '1';
  process.env.KYORA_SKIP_ONBOARDING = '1';
}

/** The talk check's microphone: Chromium's fake one plays this file, which the check writes just
 *  before it turns the microphone on (the file is read when the capture opens). */
const talkMic = talkCheck ? path.join(os.tmpdir(), `kyora-talk-mic-${process.pid}.wav`) : '';
if (talkCheck) {
  fs.writeFileSync(talkMic, wavBytes(new Float32Array(16_000)));
  app.commandLine.appendSwitch('use-fake-device-for-media-stream');
  app.commandLine.appendSwitch('use-file-for-fake-audio-capture', talkMic);
}

/** 16-bit mono 16 kHz WAV of float samples. */
function wavBytes(samples: Float32Array): Buffer {
  const buf = Buffer.alloc(44 + samples.length * 2);
  buf.write('RIFF', 0, 'ascii'); buf.writeUInt32LE(36 + samples.length * 2, 4); buf.write('WAVE', 8, 'ascii'); buf.write('fmt ', 12, 'ascii');
  buf.writeUInt32LE(16, 16); buf.writeUInt16LE(1, 20); buf.writeUInt16LE(1, 22); buf.writeUInt32LE(16_000, 24); buf.writeUInt32LE(32_000, 28);
  buf.writeUInt16LE(2, 32); buf.writeUInt16LE(16, 34); buf.write('data', 36, 'ascii'); buf.writeUInt32LE(samples.length * 2, 40);
  for (let i = 0; i < samples.length; i++) buf.writeInt16LE(Math.round(Math.max(-1, Math.min(1, samples[i])) * 32767), 44 + i * 2);
  return buf;
}

// One Kyora at a time; Windows' Run entry and shortcuts name it (also for notifications).
app.setAppUserModelId('Kyora');
if (!app.requestSingleInstanceLock()) {
  app.quit();
} else if (process.argv.includes('--quit')) {
  // The installer asks a running Kyora to save and quit; none was running.
  app.exit(0);
} else {
  // The installer (an update) or the uninstaller: save everything and quit.
  app.on('second-instance', (_e, argv) => { if (argv.includes('--quit')) app.quit(); });
  app.whenReady().then(setupCheck ? runSetupCheck : start).catch((e) => {
    console.error('Kyora failed to start:', e);
    CrashLog.write(`Start-up failed: ${e?.stack ?? e}\n`);
    app.exit(1);
  });
}

/** Where the talk check is (printed if it does not finish). */
let talkStep = 'starting';
function talkStage(step: string) {
  talkStep = step;
  Log.app.info(`Talk check: ${step}`);
}

async function start() {
  setLogDirectory(JarvisPaths.logs);
  CrashLog.install();
  StartupGuard.step('launch');
  Log.app.info(`Kyora ${version} starting (Electron ${process.versions.electron}, ${process.platform})`);
  if (talkCheck) {
    // The whole check has 12 minutes; past them it reports where it was instead of hanging.
    setTimeout(() => {
      console.log(JSON.stringify({ talk: 'failed', error: `the talk check did not finish in 12 minutes (last step: ${talkStep})` }));
      Log.app.error(`Talk check: out of time at "${talkStep}"`);
      setTimeout(() => app.exit(4), 2000);
      void flushLogs().catch(() => undefined).finally(() => app.exit(4));
    }, 12 * 60_000).unref();
  }
  StallSampler.start();
  DesktopHelper.start();
  DeviceState.powerSource = async () => {
    try { return await DesktopHelper.call<PowerStatus>('power.status', {}, 5000); } catch { return null; }
  };
  DeviceState.start();

  // The original Core ---------------------------------------------------------------------------------
  StartupGuard.step('core');
  const core = new KyoraCore(coreExe(), { restart: !smoke, log: (l) => Log.app.warn(`[core] ${l}`) });
  const ready = await withTimeout(core.start(), 20_000, `kyora-core did not start (${coreExe()})`);
  const api = new CoreAPI(core);
  const sys = await api.call<{ build: string; protocolVersion: number; totalNeurons: string }>('sys.info');
  const info: CoreInfo = { ...sys, appVersion: version, platform: process.platform };
  ipcMain.handle(IPC.coreInfo, () => info);

  // Records, the local AI runtime and the engines -------------------------------------------------------
  StartupGuard.step('records');
  const records = new RecordKeeper();
  serveRecords(records);
  const runtime = new ModelManager();
  const profile = new PerformanceProfile(runtime.llama);
  const instructions = (language: DetectedLanguage) => api.instructions(language, DeviceState.deviceName);
  const invokeTool = (name: string, args: Record<string, string>) => ToolRegistry.shared.invoke(name, args);
  let controller: JarvisController | undefined;
  const localLLM = new LocalLLMEngine({ server: runtime.llama, instructions, invokeTool, toolLog: ToolRegistry.shared.log });
  const deepThink = new DeepThinkEngine({
    server: runtime.llama, instructions, invokeTool,
    thinkingBudget: () => profile.thinkingBudget(),
    enabled: () => controller?.deepThinkEnabled ?? false,
  });
  profile.useServer(localLLM);
  profile.useServer(deepThink, true);
  const fallback = new FallbackEngine();

  // Voice ---------------------------------------------------------------------------------------------------
  const audio = new RendererAudioBridge();
  // English: Kokoro (models\Kokoro, on the CPU unless the setting asks for the GPU); Korean and the
  // fallback: Windows' own voices through the desktop helper.
  // Kokoro's network runs in a utility process (onnxruntime would hold up this one for every sentence).
  const kokoroWorker = path.join(__dirname, 'kokoroWorker.cjs');
  const kokoroProcess = fs.existsSync(kokoroWorker) ? new KokoroProcess(kokoroWorker) : undefined;
  const kokoro = new KokoroEngine(api, path.join(modelsDir, 'Kokoro'), {
    provider: () => (Defaults.string('KyoraKokoroDevice') === 'gpu' ? 'dml' : 'cpu'),
    runner: kokoroProcess ? () => kokoroProcess : undefined,
  });
  const systemVoice = new SystemVoice();
  const speech = new SpeechOutputService({
    kokoro,
    system: systemVoice,
    texture: (samples, rate) => api.voiceTexture(samples, rate),
  }, audio.speaker);
  const preferred: DetectedLanguage = app.getPreferredSystemLanguages().some((l) => l.toLowerCase().startsWith('ko'))
    && !app.getPreferredSystemLanguages()[0]?.toLowerCase().startsWith('en') ? 'ko' : 'en';
  const speechInput = new SpeechInputService({ core: api, whisper: runtime.whisper, microphone: audio.microphone, preferredLanguage: preferred });
  // A new HUD (Explorer restarted, the renderer was reloaded): the microphone starts again in it.
  audio.onReady = (first) => { if (!first && speechInput.isRunning) speechInput.ensureListening(true); };
  speechInput.onRecogniserTrouble = (problem) => {
    Log.voice.error(`Recogniser trouble: ${problem} — continuing on the CPU`);
    void runtime.useRecogniserOn('cpu');
  };
  speechInput.onSwitchEngine = (engine) => { void runtime.useRecogniserOn(engine); };
  // Silero's network decides where speech begins and ends (models\vad; downloaded with the speech
  // model, and by itself after an update): quiet speech and speech over the fans get through.
  void loadSpeechDetector(speechInput);

  // Everything else -------------------------------------------------------------------------------------
  // The video studio: the plan and frames from the core (and a few renderer processes), drawn and
  // encoded on a hidden page, the sound muxed by FFmpeg.
  let deskRef: DesktopWindows | null = null;
  const videoPage = new VideoPageHost(() => deskRef!.pageOptions);
  let nvidia = false;
  void hasNvidiaGPU().then((v) => { nvidia = v; });
  // Pictures for generated-art videos: SD-Turbo, fetched when the user asks for it.
  const imageProcess = new ImageProcess(path.join(__dirname, 'imageWorker.cjs'), {
    gpu: () => true, freeVRAM: () => DeviceState.freeVRAM(), yieldGPU: () => runtime.yieldGPU(),
  });
  let bootRef: FirstBoot | null = null;
  const video = new VideoStudio({
    core: api, coreExe: coreExe(), page: videoPage,
    narrate: (text, language) => speech.narrate(text, language),
    get videosDir() { return JarvisPaths.videos; },
    cacheDir: path.join(app.getPath('temp'), 'Kyora', 'VideoMedia'),
    // Chromium's network stack (the PC's proxy settings); KYORA_FETCH=node uses Node's (development).
    fetch: (url) => fetchBytes(url, process.env.KYORA_FETCH === 'node' ? fetch : (net.fetch as unknown as typeof fetch)),
    get nvidia() { return nvidia; },
    images: {
      get available() { return imageProcess.available; },
      generate: (description, seed) => imageProcess.generate(illustrationPrompt(description), seed),
      finish: () => imageProcess.finish(),
    },
    imageModel: {
      missingBytes: () => bootRef?.rowMissing('image') ?? 0,
      fetch: (onProgress) => (bootRef ? bootRef.fetchRow('image', onProgress) : Promise.resolve(false)),
      device: () => imageProcess.lastDevice,
    },
    ffmpegReady: () => !!mediaTool('ffmpeg'),
    gpu3D: () => videoPage.webgl2 !== false,
    // The RTX laptop makes 1080p videos by default (the iPad made 720p); a size asked for always wins.
    defaultHeight: () => (nvidia ? 1080 : 720),
  });
  const vision = new CameraVisionService(api);
  const screenShare = new ScreenShareService(api);
  screenShare.modelCanSee = () => runtime.llama.canSee;
  controller = new JarvisController({
    core: api, records, speech, speechInput, addressee: new AddresseeService(api, records),
    localLLM, deepThink, fallback,
    scene: new SceneController(api, records), hands: new HandTrackingService(), vision, screenShare,
    web: new WebAgent(records), music: new MusicService(api, records), personal: new PersonalDataTools(records),
    studio: new StudioController(api, new CodeAgent(() => (runtime.llama.ready ? runtime.llama : null))), video, performance: profile,
  });
  const c = controller;
  c.runtime = runtime;
  c.speechEngines = { kokoro };
  vision.korean = () => c.currentLanguage === 'ko';
  runtime.llama.on('status', (s: string) => { c.llmStatus = s; c.touch('deepThinkAvailable'); });
  core.on('lattice.tick', (tick: unknown) => broadcast(IPC.latticeTick, tick));
  // The 3D project (Projects/current.json) opens in the core; designs ask the local model for parts.
  void c.scene.open();
  core.handle('host.designer', async (p: any) => designParts(runtime, String(p?.instructions ?? ''), String(p?.prompt ?? '')));


  // "Open X" knows every installed app.
  AppCatalog.core = api;
  void AppCatalog.knownNames().then((names) => api.setKnownApps(names)).catch(() => {});

  // Timers and alarms ring after restarts and appear in the conversation.
  DeviceControls.alerts.onFire = (alert) => {
    const language: DetectedLanguage = /[가-힣]/.test(alert.body) ? 'ko' : 'en';
    c.appendMessage('assistant', alert.body, language);
    c.records.logMessage('assistant', alert.body, language, null);
    c.speech.speak(alert.body, language);
  };
  DeviceControls.alerts.restore();

  // The HUD ---------------------------------------------------------------------------------------------
  StartupGuard.step('controller');
  await c.prepare();
  c.on('state', (patch) => broadcast(IPC.statePatch, patch));
  c.on('messages', (op) => broadcast(IPC.messages, op));
  ipcMain.handle(IPC.state, () => c.snapshot());
  ipcMain.handle(IPC.act, (_e, request: { name: ActionName; args: unknown[] }) => act(c, request.name, request.args ?? []));
  let floating: FloatingWindows | undefined;
  // Kyora's vibe-coding stats, measured with this PC's language model (Settings › coding).
  const codingStats = new CodingStats(api, () => (runtime.llama.ready ? runtime.llama : null),
    () => (runtime.llmModel ? path.basename(runtime.llmModel).replace(/\.gguf$/i, '') : 'local model'));
  serveSettings({
    c, runtime, kokoro, systemVoice, idle: () => !c.busy && (c.phase === 'listening' || c.phase === 'asleep'),
    onPip: (on) => floating?.setPip(on), coding: codingStats,
  });
  const inputCheck = serveInputCheck(c, runtime, api);
  serveKeyboard(api);
  c.on('state', (patch) => { if (patch.showInputCheck === true) inputCheck.opened(); });
  // The brain panel: the cloud is computed once by the core (the original's geometry) and kept.
  let cloud: ReturnType<typeof api.brainCloud> | undefined;
  ipcMain.handle(IPC.brain, async (_e, r: { kind: 'cloud' | 'stats' }) => {
    if (r?.kind === 'cloud') return (cloud ??= api.brainCloud());
    if (r?.kind === 'stats') return c.brain ? api.brainStats(c.brain).catch(() => null) : null;
    return null;
  });

  StartupGuard.step('runtime');
  void runtime.start();
  const firstBoot = await prepareFirstBoot(c, runtime, kokoro).then((b) => { bootRef = b; return b; }).catch((e) => {
    Log.app.error(`Setup: ${e?.message ?? e}`);
    return null;
  });

  serveAppScheme(path.join(__dirname, 'renderer'), modelsDir, () => JarvisPaths.videos);
  // Microphone and camera for Kyora's own pages (nothing else ever loads in its windows).
  session.defaultSession.setPermissionRequestHandler((_wc, permission, callback) => callback(permission === 'media' || permission === 'clipboard-read'));
  session.defaultSession.setPermissionCheckHandler((_wc, permission) => permission === 'media' || permission === 'clipboard-read');

  const desk = new DesktopWindows(c, {
    smoke, windowed, preload: path.join(__dirname, 'preload.cjs'), page: path.join(__dirname, 'renderer', 'index.html'),
  });
  desktop = desk;
  // Automated UI tests (scripts/capture.mjs) drive the controller from the main process.
  if (process.env.KYORA_TEST_HOOKS === '1') (globalThis as any).__kyora = { c, desk, records, api, coding: codingStats, video, get camera() { return cameraHub; }, get analyzer() { return sceneAnalyzer; } };
  await desk.createHud();
  if (!smoke && !talkCheck) installShell(c, desk);
  // The brain saved every half hour, and consolidated while the PC rests on mains power.
  if (!smoke && !desktopCheck) startBackgroundTasks(c);
  serveBrowser(c, desk);
  serveStudio(c, desk);
  deskRef = desk;
  serveVideo(c, video, desk);
  // The 3D space: floating above other apps, or pinned in the desktop's HUD.
  c.spacePinned = c.records.setting('spacePinned') === '1';
  projection = new ProjectionHost(c, desk, api);
  // Hand tracking: the camera page's hand model, the original Core's gestures (one interpreter, kept
  // across starts as on the iPad; made again if the core restarts).
  const camera = new VisionHub(desk);
  cameraHub = camera;
  // Vision: the camera page's models, the text reader (a utility process; on the NVIDIA card through
  // DirectML when there is one) and the Core understand camera frames, shared screens and pictures.
  const ocr = new OcrProcess(path.join(__dirname, 'ocrWorker.cjs'), () => nvidia || process.platform === 'win32');
  const analyzer = new VisionAnalyzer(camera, ocr, api);
  c.vision.hub = camera;
  c.screenShare.analyzer = analyzer;
  // Files sent with a message (AttachmentReader): pictures understood as the camera is, PDFs read with
  // pdf.js (a scan's first pages through the text reader), recordings and videos through FFmpeg and the
  // speech recogniser (frames at 10 / 50 / 90 % looked at).
  AttachmentReader.platform.image = async (file) => {
    const picture = nativeImage.createFromPath(file);
    if (picture.isEmpty()) return null;
    const { width, height } = picture.getSize();
    const scaled = Math.max(width, height) > 1280 ? picture.resize(width >= height ? { width: 1280 } : { height: 1280 }) : picture;
    const dataURL = 'data:image/jpeg;base64,' + scaled.toJPEG(85).toString('base64');
    const sharp = Math.max(width, height) > 2048 ? picture.resize(width >= height ? { width: 2048 } : { height: 2048 }) : picture;
    const scene = await analyzer.analyze('data:image/png;base64,' + sharp.toPNG().toString('base64'), 'image')
      .catch((e) => { Log.vision.error(`Attachment: the picture was not understood (${e?.message ?? e})`); return null; });
    return { width, height, dataURL, scene };
  };
  AttachmentReader.platform.pdf = async (file) => camera.pdfText(new Uint8Array(fs.readFileSync(file)), 60);
  AttachmentReader.platform.pdfScan = async (file, pages) => {
    const renders = await camera.pdfRender(new Uint8Array(fs.readFileSync(file)), pages);
    const out: (string | null)[] = [];
    for (const page of renders) {
      const image = nativeImage.createFromDataURL(page);
      const { width, height } = image.getSize();
      const lines = await ocr.read({ width, height, data: new Uint8Array(image.toBitmap()), order: 'bgra' }, { maxSide: 2048 }).catch(() => []);
      out.push(lines.length ? lines.map((l) => l.text).join('\n') : null);
    }
    return out;
  };
  AttachmentReader.platform.duration = (file) => mediaDuration(file);
  AttachmentReader.platform.transcribe = async (file, timeoutSeconds) => {
    // At most ten minutes of a recording are listened to (the original's speech request had its own limit).
    const samples = await mediaSamples(file, 600, timeoutSeconds * 1000);
    if (samples.length < 16_000 / 2) return null;
    const r = await runtime.whisper.transcribe(samples, { language: 'auto' });
    const text = r.text.trim();
    return text || null;
  };
  AttachmentReader.platform.frameScene = async (file, seconds) => {
    const jpeg = await mediaFrame(file, seconds);
    return jpeg ? analyzer.analyze('data:image/jpeg;base64,' + jpeg.toString('base64'), 'image') : null;
  };
  // The "look at me" cue for who Kyora is spoken to (Settings › attention; off by default).
  c.addressee.attention = new AttentionService(camera);
  c.addressee.updateAttention(c.phase !== 'asleep');
  sceneAnalyzer = analyzer;
  textReader = ocr;
  let gestures: string | null = null;
  c.hands.hub = camera;
  c.hands.interpret = async (hands, time) => {
    gestures ??= await api.gestureCreate(true);
    try {
      return await api.gestureProcess(gestures, hands, time);
    } catch (e) {
      gestures = null;
      throw e;
    }
  };
  // The wake button and the hologram tile over other apps (only while the HUD is in the desktop).
  if (!smoke && !talkCheck) floating = new FloatingWindows(c, desk);
  app.on('before-quit', () => { desk.quitting = true; });
  app.on('window-all-closed', () => { /* Kyora lives in the tray */ });

  // The HUD's first frame is ready: show it (as the wallpaper) and start Kyora. A HUD made again
  // later (Explorer restarted) is only shown.
  ipcMain.on(IPC.rendererReady, async (e, r: { view: string }) => {
    if (r.view !== 'hud' || e.sender !== desk.hud.webContents) return;
    if (talkCheck) talkStage('the HUD reported its first frame');
    // Attaching to the desktop has its own limits; a step of Windows that never answers must still
    // not keep Kyora from starting.
    await withTimeout(desk.show(), 60_000, 'showing the HUD took more than a minute').catch((err) => Log.app.error(`Desktop: ${err?.message ?? err}`));
    await begin(r.view);
  });
  // The talk check is about the engines: when the HUD does not come up, it runs all the same (and says so).
  if (talkCheck) {
    setTimeout(() => {
      if (hudReady) return;
      Log.app.error('Talk check: the HUD did not report its first frame in 2 minutes; checking without it');
      void begin('none');
    }, 120_000);
  }

  async function begin(view: string) {
    if (hudReady) return;
    hudReady = true;
    if (talkCheck) talkStage('Kyora started');
    c.start();
    // Started by a kyora:// link (Kyora was not running): follow it, as the iPad does after its start.
    const link = smoke || desktopCheck || talkCheck ? undefined : linkIn(process.argv);
    if (link) openLink(link, c);
    // The AI engines and models download by themselves on the first start (and resume on the next).
    if (firstBoot && !smoke && !desktopCheck && !talkCheck && !c.setup?.done && Defaults.get<boolean>('KyoraAutoDownload') !== false) {
      setTimeout(() => { void runFirstBoot(firstBoot); }, 3000);
    }
    if (smoke) await runSmoke(c, api, ready, view);
    if (desktopCheck) await runDesktopCheck(c, desk, floating);
    if (talkCheck) await runTalkCheck(c, runtime, kokoro);
  }
  if (smoke) setTimeout(() => { console.error('smoke: renderer never reported ready'); app.exit(2); }, 60_000);

  // Saving at the end of the session (also when Windows shuts down or the user signs out).
  let shuttingDown = false;
  const shutdown = async () => {
    if (shuttingDown) return;
    shuttingDown = true;
    try { await c.shutdown(); } catch (e: any) { Log.app.error(`Shutdown: ${e?.message ?? e}`); }
    records.close();
    await runtime.stop().catch(() => {});
    DesktopHelper.stop();
    kokoroProcess?.stop();
    StallSampler.stop();
    await core.stop().catch(() => {});
    CrashLog.clear();
    StartupGuard.endedCleanly();
    await flushLogs();
  };
  app.on('before-quit', (e) => {
    if (shuttingDown) return;
    e.preventDefault();
    void shutdown().finally(() => app.exit(0));
  });
  powerMonitor.on('shutdown', () => { void shutdown(); });
  // Windows: shutting down, restarting or signing out ends the session; save everything first.
  desk.onSessionEnd = () => { void shutdown(); };
}

let hudReady = false;
let desktop: DesktopWindows | undefined;
let projection: ProjectionHost | undefined;
/** The camera (hand tracking, live vision), the picture analyzer and the text reader, for the tests' hooks
 *  and the desktop check. */
let cameraHub: VisionHub | undefined;
let sceneAnalyzer: VisionAnalyzer | undefined;
let textReader: OcrProcess | undefined;

// The first-boot download ----------------------------------------------------------------------------------

function manifestFile(): string | null {
  const candidates = [
    process.env.KYORA_MANIFEST,
    installRoot ? path.join(installRoot, 'setup', 'manifest.json') : undefined,
    repoRoot ? path.join(repoRoot, 'pc', 'setup', 'manifest.json') : undefined,
  ];
  return candidates.find((f): f is string => !!f && fs.existsSync(f)) ?? null;
}

/** The download of the AI engines and models (setup\manifest.json), shown by the onboarding card.
 *  Windows only: the engines are Windows builds (elsewhere only with KYORA_MANIFEST, for tests). */
/** Silero's speech detector for the microphone, once its model is installed (else the energy detector). */
async function loadSpeechDetector(speechInput: SpeechInputService) {
  if (speechInput.neuralVADLoaded) return;
  const vad = await SileroVAD.open(path.join(modelsDir, 'vad', 'silero_vad.onnx'),
    (why) => Log.voice.warn(`Speech detector: no Silero network (${why}); the energy detector decides`));
  if (vad) speechInput.useNeuralVAD(vad);
}

async function prepareFirstBoot(c: JarvisController, runtime: ModelManager, kokoro: KokoroEngine): Promise<FirstBoot | null> {
  if (process.platform !== 'win32' && !process.env.KYORA_MANIFEST) return null;
  const file = manifestFile();
  if (!file) { Log.app.warn('Setup: no download manifest; the AI engines and models are not downloaded'); return null; }
  const manifest = JSON.parse(fs.readFileSync(file, 'utf8')) as Manifest;
  // The language model restarts only between turns.
  const idle = () => !c.busy && (c.phase === 'listening' || c.phase === 'asleep');
  let reloadTimer: NodeJS.Timeout | undefined;
  const boot: FirstBoot = new FirstBoot({
    manifest, root: programRoot, nvidia: hasNvidiaGPU,
    fetch: (url, init) => net.fetch(url, init),
    onState: (s) => { c.setup = s; },
    log: (line) => Log.app.info(`Setup: ${line}`),
    release: (item) => runtime.release(path.join(programRoot, item.dest)),
    onInstalled: async (item) => {
      Log.app.info(`Setup: ${item.id} is in place`);
      if (item.dest.startsWith('models/vad/')) {
        await loadSpeechDetector(c.speechInput);
      } else if (item.row === 'kokoro') {
        // The voice loads once all of its files (dictionaries, the four voices) are in.
        if (manifest.items.filter((i) => i.row === 'kokoro').every((i) => boot.installed(i)) && !kokoro.ready) await c.loadKokoroIfInstalled();
      } else if (/^(bin\/(llama|whisper)|models\/(llm|llm-eco|whisper))\//.test(item.dest + '/')) {
        clearTimeout(reloadTimer);
        reloadTimer = setTimeout(() => { void runtime.reload(idle); }, 500);
      }
    },
  });
  c.setup = await boot.preview();
  c.setupRunner = () => runFirstBoot(boot);
  Log.app.info(`Setup: ${c.setup.done ? 'every engine and model is in place' : `${c.setup.items.length} download rows waiting`}`);
  return boot;
}

async function runSetupCheck() {
  setLogDirectory(JarvisPaths.logs);
  const file = manifestFile();
  if (!file) { console.log(JSON.stringify({ setup: 'no-manifest' })); app.exit(2); return; }
  const manifest = JSON.parse(fs.readFileSync(file, 'utf8')) as Manifest;
  const boot = new FirstBoot({
    manifest, root: programRoot, nvidia: hasNvidiaGPU, fetch: (url, init) => net.fetch(url, init),
    log: (line) => console.error(`[setup] ${line}`),
  });
  const began = Date.now();
  const ok = await boot.run();
  // Each program an archive brought starts and answers --help (a missing DLL shows here), and offers
  // the options Kyora starts it with (the ones marked required; the rest it does without).
  const options: Record<string, { required: string[]; optional: string[] }> = {
    'llama-server.exe': { required: ['--jinja', '--mmproj'], optional: ['--fit', '--flash-attn', '--reasoning-format', '--no-mmproj-offload', '--no-webui'] },
    'whisper-server.exe': { required: ['--vad'], optional: ['--flash-attn', '--suppress-nst'] },
  };
  const ran: Record<string, { code: number | string | null; usage: boolean; missing: string[]; without: string[] }> = {};
  for (const item of manifest.items.filter((i) => i.archive && i.expect && boot.installed(i))) {
    const exe = path.join(programRoot, item.dest, item.expect!);
    ran[item.id] = await new Promise((resolve) => {
      execFile(exe, ['--help'], { timeout: 30_000, windowsHide: true, maxBuffer: 8 << 20 }, (err, stdout, stderr) => {
        const help = `${stdout}${stderr}`;
        const offers = (flag: string) => new RegExp(`(^|[\\s,])${flag.replace(/-/g, '\\-')}([\\s,=]|$)`, 'm').test(help);
        const want = options[item.expect!.toLowerCase()] ?? { required: [], optional: [] };
        resolve({
          code: err ? ((err as any).code ?? 'error') : 0, usage: /usage|options/i.test(help),
          missing: want.required.filter((f) => !offers(f)), without: want.optional.filter((f) => !offers(f)),
        });
      });
    });
  }
  const stillNeeded = (await boot.needed()).map((i) => i.id);
  console.log(JSON.stringify({
    setup: ok ? 'ok' : 'failed', seconds: Math.round((Date.now() - began) / 1000), root: programRoot,
    rows: boot.state.items.map((i) => ({ id: i.id, state: i.state, total: i.total, error: i.error })), error: boot.state.error, ran, stillNeeded,
  }));
  app.exit(ok && stillNeeded.length === 0 && Object.values(ran).every((r) => r.usage && r.missing.length === 0) ? 0 : 3);
}

let firstBootRetries = 0;
/** Run the download; after a failure (the connection), try again a few minutes later. */
async function runFirstBoot(boot: FirstBoot): Promise<boolean> {
  const ok = await boot.run();
  if (!ok && firstBootRetries < 3 && !/disk space/i.test(boot.state.error ?? '')) {
    const minutes = [2, 5, 15][firstBootRetries++];
    Log.app.warn(`Setup: trying the downloads again in ${minutes} min`);
    setTimeout(() => { void runFirstBoot(boot); }, minutes * 60_000);
  }
  return ok;
}

// IPC to every window -----------------------------------------------------------------------------------

function broadcast(channel: string, value: unknown) {
  const all: BrowserWindow[] = desktop?.all ?? [];
  for (const w of all) if (!w.isDestroyed() && !w.webContents.isLoading()) w.webContents.send(channel, value);
}

/** A user action from the HUD (only the listed ones; arguments as the controller takes them). */
async function act(c: JarvisController, name: ActionName, args: unknown[]): Promise<unknown> {
  if (!ACTIONS.includes(name)) throw new Error(`unknown action ${name}`);
  const a = args as any[];
  switch (name) {
    case 'submit': c.submit(String(a[0] ?? ''), a[1] === 'button' ? 'button' : 'text'); return true;
    case 'closeInputCheck': c.showInputCheck = false; return true;
    case 'openInputCheck': c.showInputCheck = true; return true;
    case 'wake': c.wake('button'); return true;
    case 'openLink': {
      const url = String(a[0] ?? '');
      // Web pages, Kyora's files, and the Windows settings pages Kyora points to (the microphone's).
      if (/^https?:\/\//i.test(url) || /^file:\/\//i.test(url) || /^ms-settings:[a-z-]+$/i.test(url)) await shell.openExternal(url);
      return true;
    }
    case 'openPrivacySettings':
      await shell.openExternal(a[0] === 'camera' ? 'ms-settings:privacy-webcam' : 'ms-settings:privacy-microphone');
      return true;
    case 'checkPermissions': {
      const [microphone, camera] = await Promise.all([privacyAccess('microphone'), privacyAccess('camera')]);
      if (microphone === 'denied') await shell.openExternal('ms-settings:privacy-microphone');
      else if (camera === 'denied') await shell.openExternal('ms-settings:privacy-webcam');
      return { microphone, camera };
    }
    case 'pasteClipboard': return pasteClipboard(c);
    case 'attachCameraPhoto': {
      const file = await c.vision.capturePhoto();
      if (file) c.attach([file]);
      else {
        const ko = c.currentLanguage === 'ko';
        const text = c.vision.whyNotOn(ko);
        c.appendMessage('assistant', text, c.currentLanguage);
        c.speech.speak(text, c.currentLanguage);
      }
      return !!file;
    }
    case 'musicPlayPause': return c.music.isPlaying ? c.music.pause() : c.music.resume();
    case 'musicNext': return c.music.next();
    case 'startSetup': return c.startSetup();
    case 'bringToFront': await desktop?.focusMode(true); return true;
    // The camera card (VisionWindow): flip the camera, fold it to its caption, stop; the screen card: stop.
    case 'switchCamera': {
      const [, message] = await c.vision.switchCamera('toggle', c.handTrackingEnabled, c.currentLanguage === 'ko');
      c.vision.onChange?.();
      return message;
    }
    case 'collapseVision': c.vision.windowCollapsed = !c.vision.windowCollapsed; c.vision.onChange?.(); return true;
    case 'stopVision': c.vision.stop(); c.vision.onChange?.(); return true;
    case 'stopScreenShare': c.screenShare.stop(); return true;
    default: {
      const method = (c as any)[name];
      if (typeof method !== 'function') throw new Error(`action ${name} is not available`);
      return await method.apply(c, a);
    }
  }
}

/** "Paste": a picture or copied files are attached; text goes back to the text field. Copied files come
 *  from the helper (Explorer's file list); pictures and text from Electron's (async) clipboard. */
async function pasteClipboard(c: JarvisController): Promise<{ text: string } | { attached: number }> {
  const files: string[] = [];
  if (DesktopHelper.available) {
    try {
      const r = await DesktopHelper.call<{ files?: string[] }>('clipboard.files', {}, 5000);
      for (const f of r.files ?? []) if (f && fs.existsSync(f)) files.push(f);
    } catch (e: any) { Log.app.warn(`Clipboard files: ${e?.message ?? e}`); }
  }
  if (!files.length) {
    try {
      for (const item of await clipboard.read()) {
        const type = item.types.find((t) => /^image\/(png|jpeg|gif|webp|bmp)$/.test(t));
        if (!type) continue;
        const blob = await item.getType(type);
        if (!(blob instanceof Blob)) continue;
        const ext = type === 'image/jpeg' ? 'jpg' : type.slice('image/'.length);
        const file = path.join(newInboxFolder(), `pasted-${Math.floor(Date.now() / 1000)}.${ext}`);
        fs.writeFileSync(file, Buffer.from(await blob.arrayBuffer()));
        files.push(file);
        break;
      }
    } catch (e: any) { Log.app.warn(`Clipboard picture: ${e?.message ?? e}`); }
  }
  if (files.length) { c.attach(files); return { attached: files.length }; }
  return { text: await clipboard.readText().catch(() => '') };
}

// Smoke test --------------------------------------------------------------------------------------------

/** One command through the whole path (grammar → brain → executor → reply), then a clean exit. */
async function runSmoke(c: JarvisController, api: CoreAPI, ready: { build: string; protocolVersion: number }, view: string) {
  try {
    const pong = await api.call<{ pong: boolean }>('sys.ping');
    const before = c.messages.length;
    c.submit('what time is it', 'text');
    let reply = '';
    for (let waited = 0; waited < 200 && !reply; waited++) {
      await new Promise((r) => setTimeout(r, 100));
      const answer = c.messages.slice(before).find((m) => m.role === 'assistant' && !m.isStreaming);
      if (answer) reply = answer.text;
    }
    StartupGuard.endedCleanly();
    console.log(JSON.stringify({
      smoke: reply ? 'ok' : 'no-reply', core: ready.build, protocol: ready.protocolVersion, view, pong: pong.pong,
      electron: process.versions.electron, reply, llm: c.llmStatus, records: JarvisPaths.database,
      // The conversation of earlier sessions, shown again at the start (a second run with the same records).
      restored: c.messages.filter((m) => m.restored).length,
    }));
    app.exit(reply ? 0 : 3);
  } catch (e: any) {
    console.error('smoke failed:', e?.stack ?? e);
    app.exit(4);
  }
}

/** --talk-check: type a question to Kyora and wait for the language model's answer (llama-server, the
 *  chat template, the streamed GeneratedReply), have Kokoro say it, then have whisper-server hear a
 *  sentence Kokoro speaks. Prints one JSON line with what each step took; exits 0 when all three worked. */
async function runTalkCheck(c: JarvisController, runtime: ModelManager, kokoro: KokoroEngine) {
  const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
  const report: Record<string, unknown> = { talk: 'failed' };
  const done = (ok: boolean) => {
    if (desktop) desktop.quitting = true;
    report.talk = ok ? 'ok' : 'failed';
    talkStage(ok ? 'passed' : `failed: ${String(report.error ?? '').split('\n')[0]}`);
    console.log(JSON.stringify(report));
    StartupGuard.endedCleanly();
    // Leaving even if the log cannot be written out.
    setTimeout(() => app.exit(ok ? 0 : 3), 10_000).unref();
    void flushLogs().catch(() => undefined).finally(() => app.exit(ok ? 0 : 3));
  };
  try {
    // 1. The language model answers a question only it can answer.
    // A server is "ready" once it answers; one that crashed or never started is given up on.
    const serverUp = async (server: { status: string; whenReady(ms?: number): Promise<boolean> }, ms: number) => {
      const end = Date.now() + ms;
      while (Date.now() < end) {
        if (await server.whenReady(60_000)) return true;
        if (/crashed|not installed/.test(server.status)) return false;
        await sleep(1000);
      }
      return false;
    };
    let began = Date.now();
    talkStage(`waiting for the language model (${runtime.llama.status})`);
    const llmReady = await serverUp(runtime.llama as any, 600_000);
    report.llm = { model: runtime.llmModel, backend: runtime.backend, ready: llmReady, status: runtime.llama.status, loadSeconds: Math.round((Date.now() - began) / 1000) };
    if (!llmReady) { report.error = `language model did not start (${runtime.llama.status})`; return done(false); }
    let requests = 0;
    const llama = runtime.llama as any;
    for (const name of ['chat', 'chatStream']) {
      const original = llama[name].bind(llama);
      llama[name] = (...a: unknown[]) => { requests++; return original(...a); };
    }
    const before = c.messages.length;
    began = Date.now();
    talkStage(`asking the language model (${runtime.llama.status})`);
    // Typed into the field and sent with Return, as a person does (the field had text until then).
    c.noteTyping(true);
    c.submit('In one short sentence, explain why the sky looks blue.', 'text');
    let reply = '';
    for (let waited = 0; waited < 3000 && !reply; waited++) {
      await sleep(100);
      const answer = c.messages.slice(before).find((m) => m.role === 'assistant' && !m.isStreaming && m.text.trim());
      if (answer) reply = answer.text.trim();
    }
    report.reply = reply;
    report.replySeconds = Math.round((Date.now() - began) / 100) / 10;
    report.llmRequests = requests;
    report.tokensPerSecond = runtime.llama.tokensPerSecond ? Math.round(runtime.llama.tokensPerSecond * 10) / 10 : null;
    if (!reply || requests === 0) { report.error = reply ? 'the answer did not come from the language model' : 'no answer'; return done(false); }

    // 2. Kokoro says the answer (24 kHz, through onnxruntime and the core's G2P).
    began = Date.now();
    talkStage('Kokoro speaking the answer');
    if (!kokoro.ready) await withTimeout(kokoro.load(), 180_000, 'Kokoro did not load in 3 minutes');
    const spoken = await withTimeout(kokoro.synthesize(reply.slice(0, 300), 'bf_emma', 1), 180_000, 'Kokoro did not speak in 3 minutes');
    const rms = Math.sqrt(spoken.reduce((sum, v) => sum + v * v, 0) / Math.max(1, spoken.length));
    report.speech = { seconds: Math.round(spoken.length / KokoroEngine.sampleRate * 10) / 10, rms: Math.round(rms * 1000) / 1000, tookSeconds: Math.round((Date.now() - began) / 100) / 10 };
    if (spoken.length < KokoroEngine.sampleRate * 0.5 || rms < 0.005) { report.error = 'Kokoro made no audible speech'; return done(false); }

    // 3. whisper-server hears a sentence Kokoro says (resampled to 16 kHz, as the microphone path sends it).
    const sentence = 'Please open the three D space and make three red cubes.';
    const said = await withTimeout(kokoro.synthesize(sentence, 'bf_emma', 1), 180_000, 'Kokoro did not speak in 3 minutes');
    const to16k = (x: Float32Array) => {
      const ratio = KokoroEngine.sampleRate / 16_000;
      const out = new Float32Array(Math.floor(x.length / ratio));
      for (let i = 0; i < out.length; i++) {
        const at = i * ratio, j = Math.floor(at), f = at - j;
        out[i] = (x[j] ?? 0) * (1 - f) + (x[j + 1] ?? x[j] ?? 0) * f;
      }
      return out;
    };
    const at16k = to16k(said);
    began = Date.now();
    talkStage(`waiting for the speech recogniser (${runtime.whisper.status})`);
    const whisperReady = await serverUp(runtime.whisper as any, 300_000);
    if (!whisperReady) { report.error = `speech recogniser did not start (${runtime.whisper.status}, ${runtime.recogniserModel ?? 'no model'})`; return done(false); }
    talkStage('whisper hearing Kokoro');
    const heard = await withTimeout(runtime.whisper.transcribe(at16k, { language: 'en' }), 180_000, 'whisper did not answer in 3 minutes');
    const text = heard.text.trim();
    report.hearing = { model: runtime.recogniserModel, heard: text, tookSeconds: Math.round((Date.now() - began) / 100) / 10 };
    const words = text.toLowerCase();
    if (!(/red/.test(words) && /cube/.test(words) && /(open|space)/.test(words))) { report.error = 'whisper did not hear the sentence'; return done(false); }

    // 4. Kyora listens: Chromium's fake microphone plays a question, quiet and over a laptop's fans,
    // after the typed question above: the audio worklet, the speech detector, whisper, the voice
    // gate and the addressee judge, to Kyora's answer. (Every spoken sentence once failed in the
    // voice gate, and typing held speech back for good: both made Kyora deaf to speech.)
    began = Date.now();
    talkStage('listening through the microphone');
    const question = to16k(await withTimeout(kokoro.synthesize('What time is it?', 'bf_emma', 1), 180_000, 'Kokoro did not speak in 3 minutes'));
    fs.writeFileSync(talkMic, wavBytes(micRecording(question)));
    const shownBefore = c.messages.length;
    c.setMicMuted(false);
    let heardVoice = '';
    let answer = '';
    for (let waited = 0; waited < 1800 && !answer; waited++) {
      await sleep(100);
      const later = c.messages.slice(shownBefore);
      const asked = later.findIndex((m) => m.role === 'user');
      if (asked < 0) continue;
      heardVoice = later[asked].text;
      const reply = later.slice(asked + 1).find((m) => m.role === 'assistant' && !m.isStreaming && m.text.trim());
      if (reply) answer = reply.text.trim();
    }
    report.listening = {
      heard: heardVoice, answer, seconds: Math.round((Date.now() - began) / 100) / 10,
      microphone: c.speechInput.microphoneSummary, typingHeldBack: c.composing,
    };
    c.setMicMuted(true);
    if (!heardVoice) { report.error = 'Kyora did not hear the question through the microphone'; return done(false); }
    if (!/time/i.test(heardVoice)) { report.error = `Kyora heard something else: ${heardVoice}`; return done(false); }
    if (!answer) { report.error = 'Kyora heard the question but did not answer'; return done(false); }
    done(true);
  } catch (e: any) {
    report.error = e?.stack ?? String(e);
    done(false);
  }
}

/** The talk check's microphone recording: a quiet room with a laptop's fans (−50 dBFS), the
 *  sentence at −40 dBFS after 2 s, then 4 s more of the room. */
function micRecording(sentence: Float32Array): Float32Array {
  const sr = 16_000;
  const out = new Float32Array(sr * 2 + sentence.length + sr * 4);
  let seed = 7;
  const random = () => { seed = (seed * 1664525 + 1013904223) >>> 0; return seed / 2 ** 32; };
  let brown = 0;
  for (let i = 0; i < out.length; i++) {
    const w = random() * 2 - 1;
    brown = 0.98 * brown + 0.2 * w;
    out[i] = brown + 0.3 * w + 0.2 * Math.sin(2 * Math.PI * 120 * i / sr);
  }
  const rms = (x: Float32Array) => Math.sqrt(x.reduce((sum, v) => sum + v * v, 0) / Math.max(1, x.length));
  const fan = Math.pow(10, -50 / 20) / Math.max(rms(out), 1e-9);
  for (let i = 0; i < out.length; i++) out[i] *= fan;
  const voiced = sentence.filter((v) => Math.abs(v) > 0.01);
  const gain = Math.pow(10, -40 / 20) / Math.max(rms(voiced), 1e-9);
  for (let i = 0; i < sentence.length; i++) out[sr * 2 + i] += sentence[i] * gain;
  return out;
}

/** --desktop-check: report how the HUD sits in the desktop, save a screenshot, print where the core is
 *  on the screen (the CI clicks there) and whether the click reached it, then exit. */
async function runDesktopCheck(c: JarvisController, desk: DesktopWindows, floating?: FloatingWindows) {
  const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
  let clicked = false;
  let orbClicked = false;
  const tapped = c.coreTapped.bind(c);
  c.coreTapped = () => { clicked = true; tapped(); };
  const woke = c.emergencyWake.bind(c);
  c.emergencyWake = (...a: Parameters<typeof c.emergencyWake>) => { orbClicked = true; return woke(...a); };
  await sleep(3000);
  // CI minimised its windows before starting Kyora; if something still covered the desktop while
  // attaching, look again now.
  for (let tries = 0; desk.mode === 'wallpaper' && !desk.verified && tries < 3; tries++) {
    const look = await desk.checkAgain();
    Log.app.info(`Desktop check: looked again (${look})`);
    if (look !== 'seen') await sleep(2000);
  }
  const info = await DesktopHelper.call('desktop.info', {}, 5000).catch((e: any) => ({ error: e?.message ?? String(e) }));
  let shot = '';
  try {
    const display = screen.getPrimaryDisplay();
    const size = { width: Math.round(display.size.width * display.scaleFactor), height: Math.round(display.size.height * display.scaleFactor) };
    const sources = await desktopCapturer.getSources({ types: ['screen'], thumbnailSize: size });
    if (sources[0]) {
      shot = process.env.KYORA_CHECK_SHOT ?? path.join(JarvisPaths.logs, 'desktop-check.png');
      fs.writeFileSync(shot, sources[0].thumbnail.toPNG());
    }
  } catch (e: any) { Log.app.warn(`Desktop check: no screenshot (${e?.message ?? e})`); }
  // Where the core is, in physical screen pixels.
  const rect = await desk.hud.webContents.executeJavaScript(
    "(() => { const r = document.querySelector('[data-kyora-core]')?.getBoundingClientRect(); return r ? { x: r.x + r.width / 2, y: r.y + r.height / 2 } : null; })()",
  ).catch(() => null) as { x: number; y: number } | null;
  let clickAt: { x: number; y: number } | null = null;
  if (rect) {
    const b = desk.hud.getContentBounds();
    const z = desk.hud.webContents.getZoomFactor();
    const dip = { x: Math.round(b.x + rect.x * z), y: Math.round(b.y + rect.y * z) };
    clickAt = process.platform === 'win32' ? screen.dipToScreenPoint(dip) : dip;
  }
  // The wake button that floats over other apps: its centre, for a real click as well.
  let orbAt: { x: number; y: number } | null = null;
  for (let waited = 0; waited < 60 && !(floating?.orb && floating.orb.isVisible()); waited++) await sleep(250);
  if (floating?.orb && !floating.orb.isDestroyed() && floating.orb.isVisible()) {
    const o = floating.orb.getBounds();
    const dip = { x: Math.round(o.x + o.width / 2), y: Math.round(o.y + o.height / 2) };
    orbAt = process.platform === 'win32' ? screen.dipToScreenPoint(dip) : dip;
  }
  console.log(JSON.stringify({ desktopReady: true, desktop: desk.mode, verified: desk.verified, clickAt, orbAt, info, shot }));
  for (let waited = 0; waited < 40 && !(clicked && (orbClicked || !orbAt)); waited++) await sleep(500);
  // How the wake button was when the clicks were done (a missed click says why).
  const orbState = floating?.diagnostics() ?? null;
  StartupGuard.endedCleanly();
  // The 3D space floats above other apps: open it, let the particles settle on the stage, and look.
  let space: Record<string, unknown> = {};
  try {
    c.setSpaceOpen(true);
    await sleep(5000);
    space = { shown: c.spaceShown, window: projection?.windowShown ?? false, pointerCells: projection?.pointerMap ?? 0 };
    // Hand tracking on the CI's fake camera (its picture has no hands): the camera opens, the hand model
    // loads, and its frames go through the model and the core's gestures.
    if (process.env.KYORA_HANDS_CHECK === '1') {
      const began = Date.now();
      await c.setHandTracking(true);
      while (Date.now() - began < 45_000 && c.hands.isRunning && (cameraHub?.frames ?? 0) < 10) await sleep(500);
      space.hands = {
        running: c.hands.isRunning, frames: cameraHub?.frames ?? 0, status: c.hands.status || undefined,
        error: cameraHub?.lastError ?? undefined, seconds: Math.round((Date.now() - began) / 100) / 10,
      };
      await c.setHandTracking(false);
    }
    const display = screen.getPrimaryDisplay();
    const size = { width: Math.round(display.size.width * display.scaleFactor), height: Math.round(display.size.height * display.scaleFactor) };
    const sources = await desktopCapturer.getSources({ types: ['screen'], thumbnailSize: size });
    if (sources[0]) {
      const file = process.env.KYORA_SPACE_SHOT ?? path.join(JarvisPaths.logs, 'space-check.png');
      fs.writeFileSync(file, sources[0].thumbnail.toPNG());
      space.shot = file;
    }
    // Vision on Windows: the screen as it is now (the HUD, the space), looked at as a shared screen —
    // the camera page's models and the text reader (DirectML or the processor) in their own processes.
    if (process.env.KYORA_VISION_CHECK === '1' && sceneAnalyzer && sources[0]) {
      const began = Date.now();
      try {
        const scene = await sceneAnalyzer.analyze(sources[0].thumbnail.toDataURL(), 'screen');
        space.vision = {
          seconds: Math.round((Date.now() - began) / 100) / 10, reader: textReader?.provider ?? null, lines: scene.textLines.length,
          kyora: scene.textLines.some((l) => /K\.?\s*Y\.?\s*[O0]\.?\s*R\.?\s*A|LISTENING|MODELLING/i.test(l)),
          labels: scene.labels.slice(0, 3).map((l) => l.name), colors: scene.colors, sample: scene.textLines.slice(0, 4),
        };
      } catch (e: any) {
        space.vision = { error: e?.message ?? String(e) };
      }
    }
    c.setSpaceOpen(false);
    await sleep(2500);
    space.closed = !c.spaceShown;
  } catch (e: any) { space.error = e?.message ?? String(e); }
  // The studio on Windows: a snake game from the tested templates, checked in a hidden page, served to the network.
  let studio: Record<string, unknown> = {};
  if (process.env.KYORA_STUDIO_CHECK === '1') {
    const began = Date.now();
    try {
      c.studio.request('make a snake game', false);
      let r: any = null;
      while (Date.now() - began < 90_000) {
        await sleep(1000);
        r = c.studio.active?.requests?.[0];
        if (r && (r.status === 'done' || r.status === 'failed')) break;
      }
      studio = {
        status: r?.status ?? 'none', checks: r?.checks?.length ?? 0, failed: (r?.checks ?? []).filter((x: string) => x.startsWith('✗')),
        link: !!c.studio.shareLink, seconds: Math.round((Date.now() - began) / 100) / 10,
      };
      const out = await c.studio.run('ls /');
      studio.shell = out?.status === 0 && /index\.html/.test(out.combined);
    } catch (e: any) { studio.error = e?.message ?? String(e); }
  }
  // The video studio on Windows: every style, a change without the word "video", real photographs.
  let video: Record<string, unknown> = {};
  if (process.env.KYORA_VIDEO_CHECK === '1') {
    try { video = await videoCheck(c); } catch (e: any) { video = { error: e?.message ?? String(e) }; }
  }
  console.log(JSON.stringify({ desktop: desk.mode, verified: desk.verified, clicked, orbClicked, space, orbState, studio, video }));
  // Leaving on purpose: closing the HUD now is not Explorer taking it away.
  desk.quitting = true;
  await flushLogs().catch(() => undefined);
  app.exit(desk.mode === 'wallpaper' && desk.verified ? 0 : 5);
}

function withTimeout<T>(p: Promise<T>, ms: number, message: string): Promise<T> {
  return Promise.race([p, new Promise<T>((_, reject) => setTimeout(() => reject(new Error(message)), ms))]);
}

/** The Kyora keyboard: each key goes through the original Hangul composer in kyora-core (one editor
 *  for the HUD, kept between keys so syllables compose across them). */
function serveKeyboard(api: CoreAPI) {
  let editor: Promise<string> | undefined;
  const handle = () => (editor ??= api.call<{ h: string }>('keyboard.create', {}).then((r) => r.h));
  const rows = new Map<string, string[][]>();
  ipcMain.handle(IPC.keyboard, async (_e, r: KeyboardRequest) => {
    switch (r?.op) {
      case 'type': return (await api.call<{ text: string }>('keyboard.type', { h: await handle(), key: String(r.key).slice(0, 2), text: String(r.text ?? '') })).text;
      case 'paste': {
        const pasted = clipboard.readText();
        if (!pasted) return String(r.text ?? '');
        return (await api.call<{ text: string }>('keyboard.insert', { h: await handle(), string: pasted, text: String(r.text ?? '') })).text;
      }
      case 'backspace': return (await api.call<{ text: string }>('keyboard.backspace', { h: await handle(), text: String(r.text ?? '') })).text;
      case 'end': await api.call('keyboard.end', { h: await handle() }); return undefined;
      case 'rows': {
        const key = `${r.layout}:${r.shifted}`;
        if (!rows.has(key)) rows.set(key, (await api.call<{ rows: string[][] }>('keyboard.rows', { layout: r.layout, shifted: !!r.shifted })).rows);
        return rows.get(key);
      }
      case 'mode': return keyboardMode();
      default: return null;
    }
  });
}

/** The 3D designer's language model (AppleFMDesigner.design): the parts as GeneratedModelSpec JSON, at
 *  temperature 0.35 within 2,400 tokens and 60 seconds; null when the model is not running or fails
 *  (the parametric library takes over). */
async function designParts(runtime: ModelManager, instructions: string, prompt: string): Promise<unknown> {
  if (!runtime.llama.ready) return null;
  try {
    return await generateStructured(runtime.llama, {
      instructions: instructions + '\n\n' + modelSpecInstructions(), prompt, schemaName: 'GeneratedModelSpec', schema: modelSpecSchema,
      temperature: 0.35, maxTokens: 2400, signal: AbortSignal.timeout(60_000),
    });
  } catch (e: any) {
    Log.space.error(`Design generation failed: ${e?.message ?? e}`);
    return null;
  }
}
