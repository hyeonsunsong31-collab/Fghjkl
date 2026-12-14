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
import { markerHits, markersSeen, PROBE_SIZE, PROBE_SPOTS } from './screenCheck';

export type DesktopMode = 'starting' | 'wallpaper' | 'bottom' | 'window' | 'focus';

/** What a look at the screen showed: the HUD, not the HUD, or nothing to go by (other windows cover
 *  the whole desktop, or no capture). */
type ScreenLook = 'seen' | 'hidden' | 'unknown';

/** The HUD was designed for a 1032 pt tall screen (a 1080p screen above the taskbar). */
const DESIGN_HEIGHT = 1032;

interface MouseEventData { kind: 'move' | 'down' | 'up' | 'wheel' | 'leave'; x: number; y: number; button?: 'left' | 'right' | 'middle'; delta?: number; clicks?: number }

export class DesktopWindows {
  hud!: BrowserWindow;
  private overlay?: BrowserWindow;
  mode: DesktopMode = 'starting';
  private zoom = 1;
  /** The HUD's scale (CSS px to screen px): the floating windows draw at the same size. */
  get scale(): number { return this.zoom; }
  get workArea(): Rectangle { return (this.display ?? screen.getPrimaryDisplay()).workArea; }
  /** Pages shown inside the HUD as native views (the browser panel's): the desktop's mouse reaches them too. */
  childViews: () => { contents: Electron.WebContents; bounds: Rectangle }[] = () => [];
  /** The view a mouse button went down on keeps the pointer until it comes up (a drag, a selection). */
  private mouseTarget: { contents: Electron.WebContents; bounds: Rectangle } | null = null;
  /** Windows beside the HUD that also receive the controller's state (the floating ones). */
  extraWindows: () => BrowserWindow[] = () => [];
  private display!: Display;
  /** Where each of the HUD's text fields is ('chat' reports its place as the layout moves it). */
  private inputRects = new Map<string, Rectangle>();
  private overlayOpen = false;
  /** The chat's draft (other fields keep their own text in the HUD). */
  private overlayDraft = '';
  /** The field the overlay is open over, and how it was asked for. */
  private overlayField: InputRequest = { x: 0, y: 0, width: 0, height: 0, draft: '', field: 'chat' };
  private readonly windowed: boolean;
  /** Kyora is quitting: a closed HUD is not made again. */
  quitting = false;
  /** Windows is ending the session (shut down, restart, sign out). */
  onSessionEnd?: () => void;
  /** A new HUD window replaced one that was destroyed (Explorer restarted while Kyora sat in it). */
  onRecreated?: (win: BrowserWindow) => void;
  private recreations: number[] = [];
  /** A look at the screen has shown the HUD in the desktop (not only an attach that reported success). */
  verified = false;

  constructor(private readonly c: JarvisController, private readonly options: { smoke: boolean; windowed: boolean; preload: string; page: string }) {
    this.windowed = options.windowed || process.platform !== 'win32' || !DesktopHelper.available;
    // Once for the process (the HUD window itself can be made again).
    ipcMain.handle(IPC.layout, () => this.layout());
    ipcMain.on(IPC.requestInput, (_e, r: InputRequest) => this.openOverlay(r));
    ipcMain.on(IPC.inputRect, (_e, r: Omit<InputRequest, 'draft'>) => {
      const field = r.field ?? 'chat';
      this.inputRects.set(field, { x: r.x, y: r.y, width: r.width, height: r.height });
      if (this.overlayOpen && (this.overlayField.field ?? 'chat') === field) this.placeOverlay();
    });
    ipcMain.on(IPC.overlayInput, (_e, ev: OverlayEvent) => this.overlayEvent(ev));
    screen.on('display-metrics-changed', () => this.refit());
    screen.on('display-added', () => this.refit());
    screen.on('display-removed', () => this.refit());
  }

  /** All windows that receive the controller's state. */
  get all(): BrowserWindow[] { return [this.hud, this.overlay, ...this.extraWindows()].filter((w): w is BrowserWindow => !!w && !w.isDestroyed()); }

  /** The pages' common settings (the floating windows use them too). */
  get pageOptions() { return { preload: this.options.preload, page: this.options.page, webPreferences: this.webPreferences() }; }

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
  /** The variant in use when it could not be checked yet (other windows covered the desktop). */
  private unverifiedVariant: number | null = null;
  private verifyTimer?: NodeJS.Timeout;

  /** Sit in the desktop, behind the icons; `skip`: variants already found not to show. */
  private async attach(skip: number[] = []) {
    clearTimeout(this.verifyTimer);
    this.unverifiedVariant = null;
    const hwnd = this.hwnd(this.hud);
    const order = DesktopWindows.VARIANTS.map((_, i) => i).filter((i) => !skip.includes(i));
    if (this.goodVariant !== null) order.sort((a, b) => (a === this.goodVariant ? -1 : b === this.goodVariant ? 1 : 0));
    let why = skip.length ? 'not visible' : '';
    for (const i of order) {
      const variant = DesktopWindows.VARIANTS[i];
      try {
        const r = await DesktopHelper.call<{ mode: string; detail?: string }>('desktop.attach', { hwnd, ...variant }, 8000);
        if (r.mode !== 'workerw' && r.mode !== 'progman') { why = r.detail ?? 'no desktop window'; break; }
        // The window now lives inside the desktop: size it to the screen in the parent's pixels.
        await DesktopHelper.call('desktop.fit', { hwnd }, 4000).catch(() => undefined);
        const look = await this.hudOnScreen();
        // Nothing to go by: a way that showed before in this run is trusted; a new one is kept and
        // looked at again once part of the desktop shows.
        if (look === 'seen' || (look === 'unknown' && this.goodVariant === i)) {
          this.goodVariant = i;
          this.verified = true;
          this.attached(r, '');
          return;
        }
        if (look === 'unknown') {
          this.unverifiedVariant = i;
          this.attached(r, '; not checked yet: other windows cover the desktop');
          this.verifyLater(i, skip);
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

  private attached(r: { mode: string; detail?: string }, note: string) {
    this.setMode('wallpaper');
    Log.app.info(`Desktop: attached behind the icons (${r.mode}${r.detail ? `, ${r.detail}` : ''})${note}`);
    this.hud.webContents.send(IPC.layout, this.layout());
  }

  /** A way of attaching that could not be checked: look again every half minute (for an hour at most)
   *  until part of the desktop shows; if the HUD is not there after all, try the other ways. */
  private verifyLater(variant: number, skip: number[]) {
    let tries = 0;
    const look = async () => {
      if (this.mode !== 'wallpaper' || this.unverifiedVariant !== variant || this.hud.isDestroyed()) return;
      const seen = await this.hudOnScreen();
      if (this.mode !== 'wallpaper' || this.unverifiedVariant !== variant) return;
      if (seen === 'seen') {
        this.goodVariant = variant;
        this.unverifiedVariant = null;
        this.verified = true;
        Log.app.info('Desktop: the HUD shows in the desktop (checked once the desktop could be seen)');
      } else if (seen === 'hidden') {
        Log.app.warn('Desktop: the HUD does not show in the desktop after all; trying the other ways');
        await DesktopHelper.call('desktop.detach', { hwnd: this.hwnd(this.hud) }, 4000).catch(() => undefined);
        await this.attach([...skip, variant]);
      } else if (++tries < 120) {
        this.verifyTimer = setTimeout(() => void look(), 30_000);
      }
    };
    this.verifyTimer = setTimeout(() => void look(), 30_000);
  }

  /** Look again now (the desktop check of CI: its windows were just minimised). */
  async checkAgain(): Promise<ScreenLook> {
    if (this.mode !== 'wallpaper') return 'hidden';
    const look = await this.hudOnScreen();
    if (look === 'seen') {
      if (this.unverifiedVariant !== null) this.goodVariant = this.unverifiedVariant;
      this.unverifiedVariant = null;
      this.verified = true;
    }
    return look;
  }

  /** A look at the screen: where no other window covers the desktop, the HUD shows magenta squares for
   *  a moment, and a capture of the screen must find them there (a black or hidden window shows none).
   *  A capture just before they appear is the baseline. */
  private async hudOnScreen(): Promise<ScreenLook> {
    const wc = this.hud.webContents;
    const display = this.display;
    // The screen in physical pixels (the HUD fills it), and each spot on it.
    const phys = process.platform === 'win32'
      ? screen.dipToScreenRect(null, display.bounds)
      : { x: display.bounds.x, y: display.bounds.y, width: Math.round(display.bounds.width * display.scaleFactor), height: Math.round(display.bounds.height * display.scaleFactor) };
    const points = PROBE_SPOTS.map((s) => ({ x: Math.round(phys.x + s.x * phys.width), y: Math.round(phys.y + s.y * phys.height) }));
    let open: boolean[];
    try {
      const r = await DesktopHelper.call<{ visible: boolean[] }>('desktop.visibleAt', { hwnd: this.hwnd(this.hud), points }, 4000);
      open = PROBE_SPOTS.map((_, i) => r.visible?.[i] === true);
    } catch (e: any) {
      Log.app.warn(`Desktop: could not ask which parts of the desktop show (${e?.message ?? e}); looking everywhere`);
      open = PROBE_SPOTS.map(() => true);
    }
    const spots = PROBE_SPOTS.filter((_, i) => open[i]);
    if (!spots.length) {
      Log.app.info('Desktop: other windows cover the whole desktop; the screen check has to wait');
      return 'unknown';
    }
    const capture = async () => {
      // A capture that never answers (a session without a screen to copy) must not hold up the start.
      let timer: NodeJS.Timeout | undefined;
      const sources = await Promise.race([
        desktopCapturer.getSources({ types: ['screen'], thumbnailSize: { width: 1280, height: 1280 } }),
        new Promise<never>((_, reject) => { timer = setTimeout(() => reject(new Error('the screen capture did not answer in 8 s')), 8000); }),
      ]).finally(() => clearTimeout(timer));
      const source = sources.find((s) => s.display_id === String(display.id)) ?? sources[0];
      if (!source || source.thumbnail.isEmpty()) return null;
      const { width, height } = source.thumbnail.getSize();
      return { bitmap: source.thumbnail.toBitmap(), width, height };
    };
    let shown = false;
    try {
      const before = await capture();
      if (!before) { Log.app.warn('Desktop: no screen capture for the check'); return 'unknown'; }
      const scale = before.width / phys.width;
      const at = spots.map((s) => ({ x: s.x * before.width, y: s.y * before.height }));
      const half = (PROBE_SIZE / 2) * this.zoom * display.scaleFactor * scale;
      wc.send(IPC.probe, { on: true, spots, size: PROBE_SIZE });
      shown = true;
      await new Promise((r) => setTimeout(r, 700));
      const after = await capture();
      if (!after || after.width !== before.width || after.height !== before.height) { Log.app.warn('Desktop: the second screen capture failed'); return 'unknown'; }
      const hitsBefore = markerHits(before.bitmap, before.width, before.height, at, half);
      const hitsAfter = markerHits(after.bitmap, after.width, after.height, at, half);
      const seen = markersSeen(hitsBefore, hitsAfter, half);
      Log.app.info(`Desktop: screen check — ${seen.filter(Boolean).length} of ${spots.length} uncovered spots show the HUD (magenta ${hitsAfter.join('/')}, before ${hitsBefore.join('/')}, ${spots.length} of ${PROBE_SPOTS.length} spots uncovered)`);
      return seen.some(Boolean) ? 'seen' : 'hidden';
    } catch (e: any) {
      Log.app.warn(`Desktop: no screen capture for the check (${e?.message ?? e})`);
      return 'unknown';
    } finally {
      if (shown && !wc.isDestroyed()) wc.send(IPC.probe, { on: false });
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

  /** The first clicks of a session are noted in the log (to tell a click the desktop never passed on
   *  from one the HUD did not take). */
  private clicksLogged = 0;

  private forwardMouse(m: MouseEventData) {
    if (m.kind === 'down' && this.clicksLogged < 3) {
      this.clicksLogged++;
      Log.app.info(`Desktop: a click on the bare desktop at ${m.x}, ${m.y}${this.mode !== 'wallpaper' && this.mode !== 'bottom' ? ` (ignored: ${this.mode})` : ''}`);
    }
    if (this.mode !== 'wallpaper' && this.mode !== 'bottom') return;
    if (this.hud.isDestroyed()) return;
    const dip = process.platform === 'win32' ? screen.screenToDipPoint({ x: m.x, y: m.y }) : { x: m.x, y: m.y };
    const b = this.hud.getContentBounds();
    let x = Math.round(dip.x - b.x), y = Math.round(dip.y - b.y);
    let wc = this.hud.webContents;
    const inside = (r: Rectangle) => x >= r.x && y >= r.y && x < r.x + r.width && y < r.y + r.height;
    const view = this.mouseTarget ?? this.childViews().find((v) => !v.contents.isDestroyed() && inside(v.bounds)) ?? null;
    if (m.kind === 'down') this.mouseTarget = view;
    if (m.kind === 'up') this.mouseTarget = null;
    if (view && !view.contents.isDestroyed()) {
      wc = view.contents;
      x -= view.bounds.x;
      y -= view.bounds.y;
    }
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
      // Esc closes an open panel first (its own Esc, as on the iPad), then puts Kyora back on the desktop.
      globalShortcut.register('Escape', () => {
        const panel = this.c.activePanel;
        if (panel && panel !== 'onboarding') this.c.showPanel(null);
        else void this.focusMode(false);
      });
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
    const r = this.inputRects.get(this.overlayField.field ?? 'chat');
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
    const field = request?.field ?? 'chat';
    // Another field's overlay was open: it closes first (its text goes back to its field).
    if (this.overlayOpen && (this.overlayField.field ?? 'chat') !== field) this.closeOverlay();
    if (request && request.width && request.height) this.inputRects.set(field, { x: request.x!, y: request.y!, width: request.width, height: request.height });
    if (field === 'chat' && request?.draft !== undefined) this.overlayDraft = request.draft;
    this.overlayField = { x: 0, y: 0, width: 0, height: 0, ...request, field, draft: field === 'chat' ? this.overlayDraft : request?.draft ?? '' };
    const w = this.ensureOverlay();
    const open = () => {
      this.placeOverlay();
      w.show();
      w.focus();
      w.webContents.focus();
      const f = this.overlayField;
      w.webContents.send(IPC.overlayOpen, { draft: f.draft, korean: this.c.currentLanguage === 'ko', field, placeholder: f.placeholder, look: f.look });
      this.overlayOpen = true;
      this.hud.webContents.send(IPC.overlayState, { open: true, draft: f.draft, field });
      if (field === 'chat') this.c.setTyping(true);
    };
    if (w.webContents.isLoading()) w.webContents.once('did-finish-load', open); else open();
  }

  private overlayEvent(ev: OverlayEvent) {
    const field = ev.field ?? 'chat';
    if (field !== 'chat') {
      // A panel's field: its text lives in the HUD; Return sends and closes, as a search field does.
      if (field !== (this.overlayField.field ?? 'chat')) return;
      this.overlayField.draft = ev.text;
      this.hud.webContents.send(IPC.fieldInput, { field, kind: ev.kind, text: ev.text });
      if (ev.kind !== 'change') this.closeOverlay();
      return;
    }
    switch (ev.kind) {
      case 'change':
        this.overlayDraft = ev.text;
        this.c.noteTyping(ev.text.trim() !== '');
        break;
      case 'send':
        // The overlay empties its field: typing is over (speech counts again without Kyora's name).
        this.overlayDraft = '';
        this.c.noteTyping(false);
        this.c.submit(ev.text.trim(), 'text');
        break;
      case 'close':
        this.closeOverlay(ev.text);
        break;
    }
  }

  closeOverlay(draft?: string) {
    if (!this.overlayOpen) return;
    this.overlayOpen = false;
    this.overlay?.hide();
    const field = this.overlayField.field ?? 'chat';
    if (field !== 'chat') {
      this.hud.webContents.send(IPC.overlayState, { open: false, draft: draft ?? this.overlayField.draft, field });
      return;
    }
    this.overlayDraft = draft ?? this.overlayDraft;
    this.hud.webContents.send(IPC.overlayState, { open: false, draft: this.overlayDraft, field });
    this.c.setTyping(false);
  }
}
