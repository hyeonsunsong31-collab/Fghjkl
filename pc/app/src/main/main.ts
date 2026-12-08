// Kyora main process: starts the original Core (kyora-core), the records, the local AI runtime and
// every service, builds the controller (the iPad's JarvisController) and connects it to the HUD.
//
//   electron out             normal start
//   electron out --smoke     start everything, run one command end to end, print a JSON line, exit
import { app, BrowserWindow, ipcMain, nativeImage, powerMonitor } from 'electron';
import path from 'node:path';
import { KyoraCore } from './core/KyoraCore';
import { CoreAPI } from './core/CoreAPI';
import { coreExe, JarvisPaths } from './paths';
import { IPC, ACTIONS, type ActionName, type CoreInfo } from '../shared/ipc';
import type { DetectedLanguage } from '../shared/types';
import { RecordKeeper } from './memory/RecordKeeper';
import { ModelManager } from './runtime/ModelManager';
import { PerformanceProfile } from './support/PerformanceProfile';
import { LocalLLMEngine } from './llm/LocalLLMEngine';
import { DeepThinkEngine } from './llm/DeepThinkEngine';
import { FallbackEngine } from './llm/FallbackEngine';
import { SpeechOutputService } from './voice/SpeechOutputService';
import { SpeechInputService } from './voice/SpeechInputService';
import { AddresseeService } from './voice/AddresseeService';
import { RendererAudioBridge } from './audio/RendererAudio';
import { SceneController } from './space/SceneController';
import { HandTrackingService } from './space/HandTrackingService';
import { CameraVisionService } from './vision/CameraVisionService';
import { ScreenShareService } from './vision/ScreenShareService';
import { WebAgent } from './tools/WebAgent';
import { MusicService } from './tools/MusicService';
import { PersonalDataTools } from './tools/PersonalDataTools';
import { StudioController } from './studio/StudioController';
import { VideoStudio } from './video/VideoStudio';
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

const smoke = process.argv.includes('--smoke');
const version = process.env.KYORA_VERSION ?? '0';

if (smoke) {
  // The smoke test types its command: no microphone, no onboarding, awake from the start.
  process.env.KYORA_NO_MIC = '1';
  process.env.KYORA_SKIP_ONBOARDING = '1';
}

if (!app.requestSingleInstanceLock()) {
  app.quit();
} else {
  app.whenReady().then(start).catch((e) => {
    console.error('Kyora failed to start:', e);
    CrashLog.write(`Start-up failed: ${e?.stack ?? e}\n`);
    app.exit(1);
  });
}

async function start() {
  setLogDirectory(JarvisPaths.logs);
  CrashLog.install();
  StartupGuard.step('launch');
  Log.app.info(`Kyora ${version} starting (Electron ${process.versions.electron}, ${process.platform})`);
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
  const speech = new SpeechOutputService({ texture: (samples, rate) => api.voiceTexture(samples, rate) }, audio.speaker);
  const preferred: DetectedLanguage = app.getPreferredSystemLanguages().some((l) => l.toLowerCase().startsWith('ko'))
    && !app.getPreferredSystemLanguages()[0]?.toLowerCase().startsWith('en') ? 'ko' : 'en';
  const speechInput = new SpeechInputService({ core: api, whisper: runtime.whisper, microphone: audio.microphone, preferredLanguage: preferred });
  speechInput.onRecogniserTrouble = (problem) => {
    Log.voice.error(`Recogniser trouble: ${problem} — continuing on the CPU`);
    void runtime.useRecogniserOn('cpu');
  };
  speechInput.onSwitchEngine = (engine) => { void runtime.useRecogniserOn(engine); };

  // Everything else -------------------------------------------------------------------------------------
  const vision = new CameraVisionService(api);
  const screenShare = new ScreenShareService(api);
  screenShare.modelCanSee = () => runtime.llama.canSee;
  controller = new JarvisController({
    core: api, records, speech, speechInput, addressee: new AddresseeService(api, records),
    localLLM, deepThink, fallback,
    scene: new SceneController(), hands: new HandTrackingService(), vision, screenShare,
    web: new WebAgent(records), music: new MusicService(api, records), personal: new PersonalDataTools(records),
    studio: new StudioController(), video: new VideoStudio(), performance: profile,
  });
  const c = controller;
  c.runtime = runtime;
  vision.korean = () => c.currentLanguage === 'ko';
  runtime.llama.on('status', (s: string) => { c.llmStatus = s; c.touch('deepThinkAvailable'); });
  core.on('lattice.tick', (tick: unknown) => broadcast(IPC.latticeTick, tick));

  // Pictures sent with a message: their size and a JPEG for the vision model (analysis arrives with vision).
  AttachmentReader.platform.image = async (file) => {
    const picture = nativeImage.createFromPath(file);
    if (picture.isEmpty()) return null;
    const { width, height } = picture.getSize();
    const scaled = Math.max(width, height) > 1280 ? picture.resize(width >= height ? { width: 1280 } : { height: 1280 }) : picture;
    return { width, height, dataURL: 'data:image/jpeg;base64,' + scaled.toJPEG(85).toString('base64'), scene: null };
  };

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

  StartupGuard.step('runtime');
  void runtime.start();

  const win = new BrowserWindow({
    width: 1280,
    height: 800,
    show: !smoke,
    backgroundColor: '#020611',
    title: 'Kyora',
    webPreferences: {
      preload: path.join(__dirname, 'preload.cjs'),
      contextIsolation: true,
      sandbox: true,
      nodeIntegration: false,
      backgroundThrottling: false,
    },
  });
  windows.add(win);
  win.on('closed', () => windows.delete(win));
  win.webContents.on('render-process-gone', (_e, d) => CrashLog.noteProcessCrash('HUD renderer', d.reason));
  win.on('unresponsive', () => StallSampler.noteRendererHang('HUD', null));

  ipcMain.once(IPC.rendererReady, async (_e, r: { view: string }) => {
    c.start();
    if (smoke) await runSmoke(c, api, ready, r.view);
  });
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
    StallSampler.stop();
    await core.stop().catch(() => {});
    CrashLog.clear();
    await flushLogs();
  };
  app.on('before-quit', (e) => {
    if (shuttingDown) return;
    e.preventDefault();
    void shutdown().finally(() => app.exit(0));
  });
  powerMonitor.on('shutdown', () => { void shutdown(); });
  app.on('second-instance', () => { if (!win.isDestroyed()) { win.show(); win.focus(); } });

  await win.loadFile(path.join(__dirname, 'renderer', 'index.html'));
}

// IPC to every window -----------------------------------------------------------------------------------

const windows = new Set<BrowserWindow>();

function broadcast(channel: string, value: unknown) {
  for (const w of windows) if (!w.isDestroyed()) w.webContents.send(channel, value);
}

/** A user action from the HUD (only the listed ones; arguments as the controller takes them). */
async function act(c: JarvisController, name: ActionName, args: unknown[]): Promise<unknown> {
  if (!ACTIONS.includes(name)) throw new Error(`unknown action ${name}`);
  const a = args as any[];
  switch (name) {
    case 'submit': c.submit(String(a[0] ?? ''), 'text'); return true;
    case 'closeInputCheck': c.showInputCheck = false; return true;
    case 'wake': c.wake('button'); return true;
    default: {
      const method = (c as any)[name];
      if (typeof method !== 'function') throw new Error(`action ${name} is not available`);
      return await method.apply(c, a);
    }
  }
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
    console.log(JSON.stringify({
      smoke: reply ? 'ok' : 'no-reply', core: ready.build, protocol: ready.protocolVersion, view, pong: pong.pong,
      electron: process.versions.electron, reply, llm: c.llmStatus, records: JarvisPaths.database,
    }));
    app.exit(reply ? 0 : 3);
  } catch (e: any) {
    console.error('smoke failed:', e?.stack ?? e);
    app.exit(4);
  }
}

function withTimeout<T>(p: Promise<T>, ms: number, message: string): Promise<T> {
  return Promise.race([p, new Promise<T>((_, reject) => setTimeout(() => reject(new Error(message)), ms))]);
}
