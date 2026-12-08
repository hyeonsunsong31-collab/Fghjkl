// Kyora's windows on the PC desktop.
//
//  • The HUD fills the primary screen behind the desktop icons, as the wallpaper (the helper attaches
//    it: WorkerW on classic desktops, Progman on Windows 11 24H2). Its layout keeps to the work area,
//    so the taskbar never covers it. Clicks on the bare desktop reach it through the helper; it cannot
//    take the keyboard there, so the input overlay opens over its text field (click it, Ctrl+Alt+K).
//    If attaching fails it stays a bottom-most window; `--windowed` (and Linux) run it as a window.
//  • Focus mode (Ctrl+Alt+Space, the tray): the HUD comes forward as a normal window until Esc.
//  • The input overlay: transparent, always on top, exactly over the HUD's field.
import { BrowserWindow, desktopCapturer, globalShortcut, ipcMain, screen, type Display, type Rectangle } from 'electron';
import { IPC, type HudLayout, type InputRequest, type OverlayEvent } from '../../shared/ipc';
import type { JarvisController } from '../agent/JarvisController';
import { DesktopHelper } from '../platform/DesktopHelper';
import { Log } from '../support/log';
import { CrashLog } from '../support/CrashLog';
import { StallSampler } from '../support/StallSampler';
import { kyoraIcon } from './icon';
import { markerPixels } from './screenCheck';

export type DesktopMode = 'starting' | 'wallpaper' | 'bottom' | 'window' | 'focus';

/** The HUD was designed for a 1032 pt tall screen (a 1080p screen above the taskbar). */
const DESIGN_HEIGHT = 1032;

interface MouseEventData { kind: 'move' | 'down' | 'up' | 'wheel' | 'leave'; x: number; y: number; button?: 'left' | 'right' | 'middle'; delta?: number; clicks?: number }

export class DesktopWindows {
  hud!: BrowserWindow;
  private overlay?: BrowserWindow;
  mode: DesktopMode = 'starting';
  private zoom = 1;
  private display!: Display;
  private inputRect: Rectangle | null = null;
  private overlayOpen = false;
  private overlayDraft = '';
  private readonly windowed: boolean;
  /** Kyora is quitting: a closed HUD is not made again. */
  quitting = false;
  /** Windows is ending the session (shut down, restart, sign out). */
  onSessionEnd?: () => void;
  /** A new HUD window replaced one that was destroyed (Explorer restarted while Kyora sat in it). */
  onRecreated?: (win: BrowserWindow) => void;
  private recreations: number[] = [];

  constructor(private readonly c: JarvisController, private readonly options: { smoke: boolean; windowed: boolean; preload: string; page: string }) {
    this.windowed = options.windowed || process.platform !== 'win32' || !DesktopHelper.available;
    // Once for the process (the HUD window itself can be made again).
    ipcMain.handle(IPC.layout, () => this.layout());
    ipcMain.on(IPC.requestInput, (_e, r: InputRequest) => this.openOverlay(r));
    ipcMain.on(IPC.inputRect, (_e, r: Rectangle) => { this.inputRect = r; if (this.overlayOpen) this.placeOverlay(); });
    ipcMain.on(IPC.overlayInput, (_e, ev: OverlayEvent) => this.overlayEvent(ev));
    screen.on('display-metrics-changed', () => this.refit());
    screen.on('display-added', () => this.refit());
    screen.on('display-removed', () => this.refit());
  }

  /** All windows that receive the controller's state. */
  get all(): BrowserWindow[] { return [this.hud, this.overlay].filter((w): w is BrowserWindow => !!w && !w.isDestroyed()); }

  private setMode(mode: DesktopMode) {
    this.mode = mode;
    this.c.desktopMode = mode;
    Log.app.info(`Desktop: ${mode}`);
  }

  private computeZoom(display: Display): number {
    return Math.max(1, Math.min(1.6, display.workArea.height / DESIGN_HEIGHT));
  }

  layout(): HudLayout {
    const b = this.hud.getContentBounds();
    const wa = this.display.workArea;
    const z = this.zoom;
    const inset = (v: number) => Math.max(0, Math.round(v / z));
    if (this.mode !== 'wallpaper' && this.mode !== 'bottom') return { insets: { top: 0, right: 0, bottom: 0, left: 0 } };
    return {
      insets: {
        top: inset(wa.y - b.y),
        left: inset(wa.x - b.x),
        right: inset(b.x + b.width - (wa.x + wa.width)),
        bottom: inset(b.y + b.height - (wa.y + wa.height)),
      },
    };
  }

  private webPreferences(): Electron.WebPreferences {
    return {
      preload: this.options.preload,
      contextIsolation: true,
      sandbox: true,
      nodeIntegration: false,
      backgroundThrottling: false,
      spellcheck: false,
    };
  }

  /** Create the HUD (shown once its first frame is painted). */
  async createHud(): Promise<BrowserWindow> {
    this.display = screen.getPrimaryDisplay();
    this.zoom = this.windowed ? 1 : this.computeZoom(this.display);
    const b = this.display.bounds;
    // KYORA_WINDOW_SIZE=1920x1032: the window's size for screenshots (tests, the design check).
    const [ww, wh] = (process.env.KYORA_WINDOW_SIZE ?? '1280x800').split('x').map((v) => parseInt(v, 10));
    const win = this.windowed
      ? new BrowserWindow({
        width: ww || 1280, height: wh || 800, useContentSize: true, minWidth: 420, minHeight: 560, show: false, backgroundColor: '#020611', title: 'Kyora', icon: kyoraIcon(),
        webPreferences: this.webPreferences(),
      })
      : new BrowserWindow({
        x: b.x, y: b.y, width: b.width, height: b.height, show: false, frame: false, resizable: false, movable: false,
        minimizable: false, maximizable: false, fullscreenable: false, skipTaskbar: true, type: 'toolbar', hasShadow: false,
        backgroundColor: '#020611', title: 'Kyora', icon: kyoraIcon(), webPreferences: this.webPreferences(),
      });
    this.hud = win;
    win.setMenuBarVisibility(false);
    win.webContents.on('render-process-gone', (_e, d) => CrashLog.noteProcessCrash('HUD renderer', d.reason));
    win.on('unresponsive', () => StallSampler.noteRendererHang('HUD', null));
    win.on('responsive', () => StallSampler.noteRendererHang('HUD', 0));
    // The page asks before it may use the microphone or the camera; only Kyora's own pages load here.
    win.webContents.setWindowOpenHandler(() => ({ action: 'deny' }));
    win.webContents.on('will-navigate', (e) => e.preventDefault());
    // In a window (development, --windowed) closing it keeps Kyora in the tray.
    win.on('close', (e) => { if (!this.quitting && this.mode === 'window' && !this.options.smoke) { e.preventDefault(); win.hide(); } });
    // Windows: shutting down, restarting or signing out ends the session; Kyora saves everything first.
    win.on('session-end', () => this.onSessionEnd?.());
    win.on('closed', () => { if (this.hud === win) this.hudClosed(); });

    await win.loadFile(this.options.page, { query: { view: 'hud' } });
    win.webContents.setZoomFactor(this.zoom);
    return win;
  }

  /** The HUD window was destroyed without Kyora quitting. A window inside the desktop goes with it when
   *  Explorer restarts or crashes: make it again (a few times a minute at most). */
  private hudClosed() {
    if (this.quitting || this.options.smoke) return;
    const now = Date.now();
    this.recreations = this.recreations.filter((t) => now - t < 60_000);
    if (this.recreations.length >= 3) { Log.app.error('Desktop: the HUD keeps being destroyed; not making it again for now'); return; }
    this.recreations.push(now);
    Log.app.error('Desktop: the HUD window was destroyed (Explorer restarted?); making it again');
    this.mode = 'starting';
    setTimeout(() => {
      void this.createHud().then((win) => this.onRecreated?.(win)).catch((e) => Log.app.error(`Desktop: could not make the HUD again: ${e?.message ?? e}`));
    }, 1500);
  }

  /** Show the HUD: as the wallpaper when possible. */
  async show() {
    const win = this.hud;
    if (this.options.smoke) { this.setMode('window'); return; }
    if (this.windowed) {
      win.show();
      this.setMode('window');
      return;
    }
    win.showInactive();
    await this.attach();
    this.watchHelper();
  }

  private hwnd(win: BrowserWindow): string {
    const handle = win.getNativeWindowHandle();
    return (handle.length >= 8 ? handle.readBigUInt64LE(0) : BigInt(handle.readUInt32LE(0))).toString();
  }

  /** The ways of sitting in the desktop, tried in order until the HUD is really seen on the screen
   *  (Windows builds differ, and a window inside the desktop can stay black on some). */
  private static readonly VARIANTS: { child: boolean; layered: 'auto' | 'true' | 'false' }[] = [
    { child: true, layered: 'auto' },
    { child: false, layered: 'auto' },
    { child: true, layered: 'false' },
    { child: true, layered: 'true' },
  ];
  /** The variant that worked last time (tried first on re-attaching). */
  private goodVariant: number | null = null;

  private async attach() {
    const hwnd = this.hwnd(this.hud);
    const order = DesktopWindows.VARIANTS.map((_, i) => i);
    if (this.goodVariant !== null) order.sort((a, b) => (a === this.goodVariant ? -1 : b === this.goodVariant ? 1 : 0));
    let why = '';
    for (const i of order) {
      const variant = DesktopWindows.VARIANTS[i];
      try {
        const r = await DesktopHelper.call<{ mode: string; detail?: string }>('desktop.attach', { hwnd, ...variant }, 8000);
        if (r.mode !== 'workerw' && r.mode !== 'progman') { why = r.detail ?? 'no desktop window'; break; }
        // The window now lives inside the desktop: size it to the screen in the parent's pixels.
        await DesktopHelper.call('desktop.fit', { hwnd }, 4000).catch(() => undefined);
        const seen = await this.hudOnScreen();
        if (seen) {
          this.goodVariant = i;
          this.setMode('wallpaper');
          Log.app.info(`Desktop: attached behind the icons (${r.mode}${r.detail ? `, ${r.detail}` : ''})`);
          this.hud.webContents.send(IPC.layout, this.layout());
          return;
        }
        why = `attached (${r.detail ?? r.mode}) but not visible`;
        Log.app.warn(`Desktop: ${why}; trying the next way`);
        await DesktopHelper.call('desktop.detach', { hwnd }, 4000).catch(() => undefined);
      } catch (e: any) {
        why = e?.message ?? String(e);
        break;
      }
    }
    Log.app.error(`Desktop: could not attach to the wallpaper (${why}); staying just above the desktop`);
    this.setMode('bottom');
    this.hud.setBounds(this.display.bounds);
    await DesktopHelper.call('window.bottom', { hwnd }).catch(() => undefined);
    if (!this.bottomWatch) {
      this.bottomWatch = true;
      this.hud.on('focus', () => { if (this.mode === 'bottom') void DesktopHelper.call('window.bottom', { hwnd: this.hwnd(this.hud) }).catch(() => undefined); });
    }
    this.hud.webContents.send(IPC.layout, this.layout());
  }
  private bottomWatch = false;

  /** A look at the screen: the HUD shows a magenta marker in the middle for a moment, and a screen
   *  capture must find it (a black or hidden window shows none). Without a capture (it can fail on
   *  some systems) the HUD is taken as visible. */
  private async hudOnScreen(): Promise<boolean> {
    const wc = this.hud.webContents;
    wc.send(IPC.probe, { on: true });
    try {
      await new Promise((r) => setTimeout(r, 900));
      const sources = await desktopCapturer.getSources({ types: ['screen'], thumbnailSize: { width: 960, height: 540 } });
      const primary = sources.find((s) => s.display_id === String(this.display.id)) ?? sources[0];
      if (!primary || primary.thumbnail.isEmpty()) return true;
      const { width, height } = primary.thumbnail.getSize();
      const found = markerPixels(primary.thumbnail.toBitmap(), width, height);
      Log.app.info(`Desktop: screen check found ${found} marker pixels`);
      return found >= 200;
    } catch (e: any) {
      Log.app.warn(`Desktop: no screen capture for the check (${e?.message ?? e})`);
      return true;
    } finally {
      if (!wc.isDestroyed()) wc.send(IPC.probe, { on: false });
    }
  }

  private helperWatching = false;

  private watchHelper() {
    if (this.helperWatching) return;
    this.helperWatching = true;
    // Clicks and the wheel on the bare desktop, forwarded to the HUD.
    DesktopHelper.on('mouse', (m: MouseEventData) => this.forwardMouse(m));
    // Explorer restarted (the desktop windows were recreated): attach again.
    DesktopHelper.on('desktop', (d: { event: string }) => {
      if (d.event === 'lost' && this.mode === 'wallpaper') { Log.app.info('Desktop: Explorer restarted; attaching again'); void this.attach(); }
    });
    DesktopHelper.on('fullscreen', (f: { active: boolean }) => this.c.setFullscreenApp(!!f.active));
    DesktopHelper.on('restarted', () => { if (this.mode === 'wallpaper' || this.mode === 'bottom') void this.attach().then(() => this.startMouse()); });
    void this.startMouse();
    void DesktopHelper.call('fullscreen.watch', { pid: process.pid }).catch(() => undefined);
  }

  private async startMouse() {
    await DesktopHelper.call('mouse.watch', { hwnd: this.hwnd(this.hud) }).catch((e) => Log.app.error(`Desktop: no mouse input for the wallpaper (${e?.message ?? e})`));
  }

  private forwardMouse(m: MouseEventData) {
    if (this.mode !== 'wallpaper' && this.mode !== 'bottom') return;
    if (this.hud.isDestroyed()) return;
    const dip = process.platform === 'win32' ? screen.screenToDipPoint({ x: m.x, y: m.y }) : { x: m.x, y: m.y };
    const b = this.hud.getContentBounds();
    const x = Math.round(dip.x - b.x), y = Math.round(dip.y - b.y);
    const wc = this.hud.webContents;
    switch (m.kind) {
      case 'move': wc.sendInputEvent({ type: 'mouseMove', x, y }); break;
      case 'leave': wc.sendInputEvent({ type: 'mouseLeave', x, y }); break;
      case 'down': wc.sendInputEvent({ type: 'mouseDown', x, y, button: m.button ?? 'left', clickCount: m.clicks ?? 1 }); break;
      case 'up': wc.sendInputEvent({ type: 'mouseUp', x, y, button: m.button ?? 'left', clickCount: m.clicks ?? 1 }); break;
      case 'wheel': wc.sendInputEvent({ type: 'mouseWheel', x, y, deltaX: 0, deltaY: m.delta ?? 0, wheelTicksX: 0, wheelTicksY: (m.delta ?? 0) / 120, canScroll: true } as Electron.MouseWheelInputEvent); break;
    }
  }

  /** The screen changed (resolution, scaling, taskbar): fill it again. */
  private refit() {
    if (this.windowed || this.hud.isDestroyed()) return;
    this.display = screen.getPrimaryDisplay();
    this.zoom = this.computeZoom(this.display);
    this.hud.webContents.setZoomFactor(this.zoom);
    if (this.mode === 'wallpaper') void DesktopHelper.call('desktop.fit', { hwnd: this.hwnd(this.hud) }).catch(() => undefined);
    else this.hud.setBounds(this.display.bounds);
    this.hud.webContents.send(IPC.layout, this.layout());
    if (this.overlayOpen) this.placeOverlay();
  }

  // Focus mode -------------------------------------------------------------------------------------------

  /** Bring the HUD forward as a normal window (to click and type everywhere); Esc sends it back. */
  async focusMode(on: boolean) {
    if (this.windowed) { this.hud.show(); this.hud.focus(); return; }
    if (on && this.mode !== 'focus') {
      await DesktopHelper.call('desktop.detach', { hwnd: this.hwnd(this.hud) }).catch(() => undefined);
      this.hud.setBounds(this.display.bounds);
      this.hud.setAlwaysOnTop(true, 'floating');
      this.hud.show();
      this.hud.focus();
      this.setMode('focus');
      this.hud.webContents.send(IPC.layout, this.layout());
      globalShortcut.register('Escape', () => { void this.focusMode(false); });
    } else if (!on && this.mode === 'focus') {
      globalShortcut.unregister('Escape');
      this.hud.setAlwaysOnTop(false);
      this.hud.blur();
      await this.attach();
    }
  }

  // The input overlay ---------------------------------------------------------------------------------------

  private ensureOverlay(): BrowserWindow {
    if (this.overlay && !this.overlay.isDestroyed()) return this.overlay;
    const w = new BrowserWindow({
      show: false, frame: false, transparent: true, resizable: false, movable: false, minimizable: false, maximizable: false,
      fullscreenable: false, skipTaskbar: true, alwaysOnTop: true, hasShadow: false, focusable: true, type: 'toolbar',
      backgroundColor: '#00000000', webPreferences: this.webPreferences(),
    });
    w.setAlwaysOnTop(true, 'screen-saver');
    w.webContents.setWindowOpenHandler(() => ({ action: 'deny' }));
    w.webContents.on('will-navigate', (e) => e.preventDefault());
    void w.loadFile(this.options.page, { query: { view: 'overlay' } }).then(() => w.webContents.setZoomFactor(this.zoom));
    this.overlay = w;
    return w;
  }

  /** The overlay's place on the screen: over the HUD's field (or centred low when it is unknown). */
  private overlayBounds(): Rectangle {
    const b = this.hud.getContentBounds();
    const z = this.zoom;
    const r = this.inputRect;
    if (!r) {
      const wa = this.display.workArea;
      return { x: Math.round(wa.x + wa.width / 2 - 300), y: Math.round(wa.y + wa.height - 120), width: 600, height: 40 };
    }
    return { x: Math.round(b.x + r.x * z), y: Math.round(b.y + r.y * z), width: Math.round(r.width * z), height: Math.round(r.height * z) };
  }

  private placeOverlay() {
    if (this.overlay && !this.overlay.isDestroyed()) this.overlay.setBounds(this.overlayBounds());
  }

  /** Open the overlay (the field was clicked, Ctrl+Alt+K, the tray). In window mode the HUD takes the keys itself. */
  openOverlay(request?: Partial<InputRequest>) {
    if (this.mode === 'window' || this.mode === 'focus') { this.hud.show(); this.hud.focus(); return; }
    if (request && request.width && request.height) this.inputRect = { x: request.x!, y: request.y!, width: request.width, height: request.height };
    if (request?.draft !== undefined) this.overlayDraft = request.draft;
    const w = this.ensureOverlay();
    const open = () => {
      this.placeOverlay();
      w.show();
      w.focus();
      w.webContents.focus();
      w.webContents.send(IPC.overlayOpen, { draft: this.overlayDraft, korean: this.c.currentLanguage === 'ko' });
      this.overlayOpen = true;
      this.hud.webContents.send(IPC.overlayState, { open: true, draft: this.overlayDraft });
      this.c.setTyping(true);
    };
    if (w.webContents.isLoading()) w.webContents.once('did-finish-load', open); else open();
  }

  private overlayEvent(ev: OverlayEvent) {
    switch (ev.kind) {
      case 'change':
        this.overlayDraft = ev.text;
        this.c.noteTyping(ev.text.trim() !== '');
        break;
      case 'send':
        this.overlayDraft = '';
        this.c.submit(ev.text.trim(), 'text');
        break;
      case 'close':
        this.closeOverlay(ev.text);
        break;
    }
  }

  closeOverlay(draft = this.overlayDraft) {
    if (!this.overlayOpen) return;
    this.overlayOpen = false;
    this.overlayDraft = draft;
    this.overlay?.hide();
    this.hud.webContents.send(IPC.overlayState, { open: false, draft });
    this.c.setTyping(false);
  }
}
