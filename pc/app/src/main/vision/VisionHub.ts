// The shared camera (Vision/CameraHub.swift): one webcam, used by hand tracking ("hands") and, with the
// camera window, by live vision ("vision"). The webcam belongs to a hidden window (the camera's page,
// renderer/vision/VisionPage.ts) that also runs the hand model on the GPU; this side opens and closes
// it, switches sides, and passes the hands of every frame on. With nobody using the camera, the camera
// is closed at once and the hidden window goes away after two minutes.
import { BrowserWindow, ipcMain } from 'electron';
import { IPC, type VisionAttention, type VisionControl, type VisionHands, type VisionReply, type VisionScene } from '../../shared/ipc';
import type { FrameAnalysis } from '../../shared/vision';
import type { SceneSummary } from '../core/CoreAPI';
import { Log } from '../support/log';
import type { DesktopWindows } from '../windows/DesktopWindows';
import type { CameraHub, CameraPosition, CameraUser } from './types';

type Subscriber = CameraUser;
/** A control without its id (each request gets one). */
type Control = VisionControl extends infer C ? C extends { id: number } ? Omit<C, 'id'> : never : never;

export class VisionHub implements CameraHub {
  private win?: BrowserWindow;
  private pageReady?: Promise<void>;
  private resolveReady?: () => void;
  private waiting = new Map<number, (r: VisionReply) => void>();
  private nextID = 1;
  private subscribers = new Set<Subscriber>();
  private idleTimer?: NodeJS.Timeout;
  position: CameraPosition = 'front';
  lastError: VisionReply['error'] | null = null;
  /** Camera frames the hand model has looked at (for the self-check and the CI). */
  frames = 0;
  /** The open camera (a media device id), for the camera card's preview. */
  deviceId: string | null = null;
  onScene?: (summary: SceneSummary, imageDataURL: string | null) => void;
  onHands?: (hands: VisionHands['hands'], time: number) => void;
  onAttention?: (face: VisionAttention['face']) => void;
  /** Turns a look at the camera into a SceneSummary (the analyzer: text, fingers, colours). */
  assemble?: (analysis: FrameAnalysis, jpeg: string | null) => Promise<SceneSummary>;
  /** Live vision: a look is being understood; the newest one that arrives meanwhile waits. */
  private assembling = false;
  private nextScene: VisionScene | null = null;

  constructor(private readonly desk: DesktopWindows) {
    ipcMain.on(IPC.visionReply, (e, r: VisionReply) => {
      if (!this.win || this.win.isDestroyed() || e.sender !== this.win.webContents) return;
      if (r.id === 0) { this.resolveReady?.(); return; }
      this.waiting.get(r.id)?.(r);
      this.waiting.delete(r.id);
    });
    ipcMain.on(IPC.visionScene, (e, scene: VisionScene) => {
      if (!this.win || this.win.isDestroyed() || e.sender !== this.win.webContents) return;
      if (!this.subscribers.has('vision')) return;
      if (this.assembling) { this.nextScene = scene; return; }
      void this.understand(scene);
    });
    ipcMain.on(IPC.visionAttention, (e, a: VisionAttention) => {
      if (!this.win || this.win.isDestroyed() || e.sender !== this.win.webContents) return;
      if (this.subscribers.has('attention')) this.onAttention?.(a.face);
    });
    ipcMain.on(IPC.visionHands, (e, h: VisionHands) => {
      if (!this.win || this.win.isDestroyed() || e.sender !== this.win.webContents) return;
      this.frames++;
      if (this.subscribers.has('hands')) this.onHands?.(h.hands, h.time);
    });
  }

  /** The camera is open for someone. */
  get active(): boolean { return this.subscribers.size > 0; }

  private ensurePage(): Promise<void> {
    clearTimeout(this.idleTimer);
    if (this.win && !this.win.isDestroyed() && this.pageReady) return this.pageReady;
    const { preload, page, webPreferences } = this.desk.pageOptions;
    const w = new BrowserWindow({
      show: false, width: 320, height: 240, frame: false, skipTaskbar: true, focusable: false, title: 'Kyora camera',
      webPreferences: { ...webPreferences, preload },
    });
    w.webContents.setWindowOpenHandler(() => ({ action: 'deny' }));
    w.webContents.on('will-navigate', (e) => e.preventDefault());
    w.webContents.on('console-message', (e) => {
      const line = (e as unknown as { message?: string }).message;
      if (line && /hand model|camera|error/i.test(line)) Log.vision.info(`Camera page: ${line}`);
    });
    const ready = new Promise<void>((resolve) => { this.resolveReady = resolve; });
    this.pageReady = ready;
    const gone = () => {
      if (this.win !== w) return;
      this.win = undefined;
      this.pageReady = undefined;
      for (const [id, answer] of this.waiting) answer({ id, ok: false, error: 'failed', message: 'the camera page closed' });
      this.waiting.clear();
    };
    w.on('closed', gone);
    w.webContents.on('render-process-gone', (_e, details) => {
      Log.vision.error(`Camera page stopped (${details.reason}); the camera closes`);
      const had = [...this.subscribers];
      gone();
      if (!w.isDestroyed()) w.destroy();
      // Hand tracking keeps going on a fresh page.
      if (had.length) void this.request({ op: 'open', position: this.position, hands: this.subscribers.has('hands') });
    });
    void w.loadFile(page, { query: { view: 'vision' } });
    this.win = w;
    return ready;
  }

  private async request(control: Control, timeoutMs = 30_000): Promise<VisionReply> {
    const id = this.nextID++;
    try {
      await withTimeout(this.ensurePage(), 30_000);
    } catch {
      return { id, ok: false, error: 'failed', message: 'the camera page did not start' };
    }
    const w = this.win;
    if (!w || w.isDestroyed()) return { id, ok: false, error: 'failed', message: 'the camera page closed' };
    return new Promise<VisionReply>((resolve) => {
      const timer = setTimeout(() => {
        if (this.waiting.delete(id)) resolve({ id, ok: false, error: 'failed', message: 'the camera did not answer' });
      }, timeoutMs);
      this.waiting.set(id, (r) => { clearTimeout(timer); resolve(r); });
      w.webContents.send(IPC.visionControl, { ...control, id } as VisionControl);
    });
  }

  /** One look at the camera into a SceneSummary for live vision (one at a time, the newest next). */
  private async understand(scene: VisionScene) {
    if (!this.assemble) return;
    this.assembling = true;
    try {
      const summary = await this.assemble(scene.analysis, scene.jpeg);
      if (this.subscribers.has('vision')) this.onScene?.(summary, scene.jpeg);
    } catch (e: any) {
      Log.vision.error(`Vision: a look at the camera could not be understood (${e?.message ?? e})`);
    } finally {
      this.assembling = false;
    }
    const next = this.nextScene;
    this.nextScene = null;
    if (next && this.subscribers.has('vision')) void this.understand(next);
  }

  async subscribe(name: Subscriber, position?: CameraPosition): Promise<boolean> {
    if (position && !this.subscribers.size) this.position = position;
    const before = new Set(this.subscribers);
    this.subscribers.add(name);
    // The first start loads the hand model (and the camera) — allow it a minute.
    const r = await this.request({ op: 'open', position: this.position, hands: this.subscribers.has('hands') }, 60_000);
    if (!r.ok) {
      this.subscribers = before;
      this.lastError = r.error ?? 'failed';
      Log.vision.error(`Camera for ${name}: ${r.error}${r.message ? ` (${r.message})` : ''}`);
      if (!this.subscribers.size) { void this.request({ op: 'close' }); this.closeLater(); }
      return false;
    }
    this.lastError = null;
    this.deviceId = r.deviceId ?? this.deviceId;
    if (!before.size) Log.vision.info(`Camera open (${this.position}: ${r.camera ?? 'camera'}) for ${name}`);
    // Live vision looks at the camera every 1.5 s; the "look at me" cue watches the nearest face.
    if (name === 'vision') void this.request({ op: 'scene', on: true });
    if (name === 'attention') {
      const a = await this.request({ op: 'attention', on: true });
      if (!a.ok) {
        this.unsubscribe('attention');
        this.lastError = a.error ?? 'failed';
        Log.vision.error(`Camera for attention: ${a.error}${a.message ? ` (${a.message})` : ''}`);
        return false;
      }
    }
    return true;
  }

  unsubscribe(name: Subscriber) {
    if (!this.subscribers.delete(name)) return;
    if (!this.subscribers.size) {
      void this.request({ op: 'close' });
      this.deviceId = null;
      Log.vision.info('Camera closed');
      this.closeLater();
    } else if (name === 'hands') {
      void this.request({ op: 'hands', on: false });
    } else if (name === 'attention') {
      void this.request({ op: 'attention', on: false });
    } else {
      void this.request({ op: 'scene', on: false });
    }
  }

  /** The hidden page goes away after two minutes without the camera (its memory with it). */
  private closeLater() {
    clearTimeout(this.idleTimer);
    this.idleTimer = setTimeout(() => {
      if (this.subscribers.size || !this.win || this.win.isDestroyed()) return;
      this.win.destroy();
    }, 120_000);
  }

  async use(position: CameraPosition): Promise<boolean> {
    if (!this.subscribers.size) { this.position = position; return true; }
    if (position === this.position) return true;
    const r = await this.request({ op: 'open', position, hands: this.subscribers.has('hands') });
    if (r.ok) { this.position = position; this.deviceId = r.deviceId ?? this.deviceId; return true; }
    Log.vision.error(`Camera: no ${position} camera (${r.error}${r.message ? `, ${r.message}` : ''})`);
    // The camera that was open stays open.
    await this.request({ op: 'open', position: this.position, hands: this.subscribers.has('hands') });
    return false;
  }

  /** FrameAnalyzer.next: a look at the camera now, understood (null after `timeoutSeconds`). */
  async next(timeoutSeconds: number): Promise<SceneSummary | null> {
    if (!this.subscribers.size || !this.assemble) return null;
    const r = await this.request({ op: 'sceneNow' }, timeoutSeconds * 1000);
    if (!r.ok || !r.analysis) return null;
    return this.assemble(r.analysis, r.jpeg ?? null);
  }

  /** An attached PDF's pages as text (pdf.js in the camera page). */
  async pdfText(bytes: Uint8Array, maxPages: number): Promise<{ pageCount: number; pages: (string | null)[] } | null> {
    const r = await this.request({ op: 'pdfText', bytes, maxPages }, 120_000);
    if (!this.subscribers.size) this.closeLater();
    return r.ok && r.pdf ? r.pdf : null;
  }

  /** An attached scan's first pages drawn as PNG data URLs. */
  async pdfRender(bytes: Uint8Array, pages: number): Promise<string[]> {
    const r = await this.request({ op: 'pdfRender', bytes, pages }, 120_000);
    if (!this.subscribers.size) this.closeLater();
    return r.ok && r.renders ? r.renders : [];
  }

  /** The models' look at a picture (its encoded bytes): the camera page opens for it if needed. */
  async analyzePicture(bytes: Uint8Array, type: string): Promise<FrameAnalysis> {
    const r = await this.request({ op: 'analyze', bytes, type }, 90_000);
    if (!r.ok || !r.analysis) throw new Error(r.message ?? r.error ?? 'the picture could not be looked at');
    if (!this.subscribers.size) this.closeLater();
    return r.analysis;
  }

  async jpegOfLatest(): Promise<Buffer | null> {
    if (!this.subscribers.size) return null;
    const r = await this.request({ op: 'jpeg' }, 5_000);
    const m = r.ok && r.jpeg ? /^data:image\/jpeg;base64,(.+)$/.exec(r.jpeg) : null;
    return m ? Buffer.from(m[1], 'base64') : null;
  }

  close() {
    clearTimeout(this.idleTimer);
    this.subscribers.clear();
    if (this.win && !this.win.isDestroyed()) this.win.destroy();
  }
}

function withTimeout<T>(p: Promise<T>, ms: number): Promise<T> {
  return new Promise<T>((resolve, reject) => {
    const t = setTimeout(() => reject(new Error('timeout')), ms);
    p.then((v) => { clearTimeout(t); resolve(v); }, (e) => { clearTimeout(t); reject(e); });
  });
}
