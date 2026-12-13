// The windows that float over every app while Kyora sits in the desktop:
//
// - the emergency wake button (requirement 9). The iPad could only draw it inside its own window
//   (iOS forbids overlays); on Windows it floats above all other windows, at the same place as the
//   HUD's own button, so the desktop looks the same and other apps can't hide it. Only its disc takes
//   clicks: the glow around it lets them through.
// - the floating hologram (the iPad's picture in picture, PresenceManager): Kyora's state over other
//   apps while it is awake. A click turns the microphone on or off (PiP's play/pause), a double
//   click brings Kyora to the front (PiP's restore), dragging moves it (remembered), × puts it away
//   until the next wake. Settings › "Floating hologram" turns it off (kv pipEnabled).
//
// Neither shows over a full-screen app (a game, a video): the HUD rests then too.
import { BrowserWindow, ipcMain, screen, type Rectangle } from 'electron';
import { IPC } from '../../shared/ipc';
import type { JarvisController } from '../agent/JarvisController';
import { Log } from '../support/log';
import type { DesktopWindows } from './DesktopWindows';

/** The button's box (CSS px): 64 for the button and room for its glow. */
const ORB_BOX = 120;
/** The HUD's button: 14 px from the right of the work area, 116 px above its bottom (wide layout). */
const ORB_RIGHT = 14, ORB_BOTTOM = 116, ORB_SIZE = 64;
/** The hologram tile (CSS px), a quarter of the PiP frame (480×270). */
const TILE_W = 240, TILE_H = 135;

/** Where the button's box goes: centred on where the HUD draws its own button. */
export function orbBounds(workArea: Rectangle, scale: number): Rectangle {
  const size = Math.round(ORB_BOX * scale);
  const cx = workArea.x + workArea.width - (ORB_RIGHT + ORB_SIZE / 2) * scale;
  const cy = workArea.y + workArea.height - (ORB_BOTTOM + ORB_SIZE / 2) * scale;
  return { x: Math.round(cx - size / 2), y: Math.round(cy - size / 2), width: size, height: size };
}

/** The tile's default place: at the right, above the wake button. */
export function tileBounds(workArea: Rectangle, scale: number, saved?: { x: number; y: number } | null): Rectangle {
  const width = Math.round(TILE_W * scale), height = Math.round(TILE_H * scale);
  const orb = orbBounds(workArea, scale);
  let x = workArea.x + workArea.width - width - Math.round(ORB_RIGHT * scale);
  let y = orb.y + Math.round((ORB_BOX - ORB_SIZE) / 2 * scale) - height - Math.round(14 * scale);
  if (saved) { x = saved.x; y = saved.y; }
  // Always fully on the screen (the display may have changed since it was dragged there).
  x = Math.max(workArea.x, Math.min(x, workArea.x + workArea.width - width));
  y = Math.max(workArea.y, Math.min(y, workArea.y + workArea.height - height));
  return { x, y, width, height };
}

export class FloatingWindows {
  orb?: BrowserWindow;
  tile?: BrowserWindow;
  /** × on the tile: away until the next wake. */
  private tileDismissed = false;
  /** Where the window and the cursor were when a drag began (screen DIPs). */
  private dragStart: { x: number; y: number; cx: number; cy: number } | null = null;
  private wasAwake = false;
  /** Whether the button takes the pointer now (only over its disc; elsewhere clicks pass through). */
  private orbTakesPointer = false;
  private pointerTimer?: NodeJS.Timeout;
  /** For the log: the first times the button took the pointer, and whether it shows. */
  private pointerNotes = 0;
  private orbShown: boolean | null = null;

  constructor(private readonly c: JarvisController, private readonly desk: DesktopWindows) {
    desk.extraWindows = () => [this.orb, this.tile].filter((w): w is BrowserWindow => !!w && !w.isDestroyed());
    ipcMain.on(IPC.floatHit, (e, r: { inside: boolean }) => {
      const w = BrowserWindow.fromWebContents(e.sender);
      if (w && w === this.orb) { this.orbTakesPointer = !!r?.inside; w.setIgnoreMouseEvents(!r?.inside, { forward: true }); }
    });
    ipcMain.on(IPC.floatDrag, (e, r: { phase: string; dx: number; dy: number }) => {
      const w = BrowserWindow.fromWebContents(e.sender);
      if (!w || w !== this.tile) return;
      // The cursor's own position (screen DIPs), not the page's numbers (they depend on its zoom).
      const cursor = screen.getCursorScreenPoint();
      if (r.phase === 'start') { const [x, y] = w.getPosition(); this.dragStart = { x, y, cx: cursor.x, cy: cursor.y }; return; }
      if (!this.dragStart) return;
      const x = Math.round(this.dragStart.x + cursor.x - this.dragStart.cx), y = Math.round(this.dragStart.y + cursor.y - this.dragStart.cy);
      w.setPosition(x, y);
      if (r.phase === 'end') {
        this.dragStart = null;
        c.records.setSetting('pipPosition', `${x},${y}`);
      }
    });
    ipcMain.on(IPC.floatClose, () => {
      this.tileDismissed = true;
      Log.app.info('Floating hologram: put away until the next wake');
      this.update();
    });
    c.on('state', (patch: Record<string, unknown>) => {
      if ('phase' in patch || 'hudPaused' in patch || 'desktopMode' in patch || 'typing' in patch) this.update();
    });
    screen.on('display-metrics-changed', () => this.place());
  }

  /** While the button shows, watch where the pointer is (the page's own pointer events do not arrive
   *  while its window lets clicks through): over the disc the button takes clicks, elsewhere not. */
  private watchPointer(on: boolean) {
    if (!on) {
      if (this.pointerTimer) Log.app.info('Floating: the wake button stops watching the pointer');
      clearInterval(this.pointerTimer);
      this.pointerTimer = undefined;
      return;
    }
    if (this.pointerTimer) return;
    Log.app.info('Floating: the wake button watches the pointer');
    this.pointerTimer = setInterval(() => {
      const w = this.orb;
      if (!w || w.isDestroyed() || !w.isVisible()) return;
      const b = w.getBounds();
      const p = screen.getCursorScreenPoint();
      const inside = Math.hypot(p.x - (b.x + b.width / 2), p.y - (b.y + b.height / 2)) <= 31 * this.desk.scale;
      if (inside === this.orbTakesPointer) return;
      this.orbTakesPointer = inside;
      w.setIgnoreMouseEvents(!inside, { forward: true });
      if (inside && this.pointerNotes < 3) { this.pointerNotes++; Log.app.info('Floating: the pointer is over the wake button (it takes clicks)'); }
    }, 40);
  }

  /** The floating windows exist only while the HUD sits in the desktop (not in a test window). */
  private get desktopModes(): boolean {
    const m = this.c.desktopMode;
    return m === 'wallpaper' || m === 'bottom' || m === 'focus';
  }

  private savedTilePosition(): { x: number; y: number } | null {
    const v = this.c.records.setting('pipPosition');
    const m = v ? /^(-?\d+),(-?\d+)$/.exec(v) : null;
    return m ? { x: Number(m[1]), y: Number(m[2]) } : null;
  }

  private make(kind: 'orb' | 'tile', bounds: Rectangle): BrowserWindow {
    const { preload, page, webPreferences } = this.desk.pageOptions;
    const w = new BrowserWindow({
      ...bounds, show: false, frame: false, transparent: true, resizable: false, movable: kind === 'tile', minimizable: false,
      maximizable: false, fullscreenable: false, skipTaskbar: true, alwaysOnTop: true, hasShadow: false, focusable: false,
      backgroundColor: '#00000000', title: kind === 'orb' ? 'Kyora wake' : 'Kyora', webPreferences: { ...webPreferences, preload },
    });
    w.setAlwaysOnTop(true, 'screen-saver');
    w.setVisibleOnAllWorkspaces?.(true);
    w.webContents.setWindowOpenHandler(() => ({ action: 'deny' }));
    w.webContents.on('will-navigate', (e) => e.preventDefault());
    if (kind === 'orb') {
      w.setIgnoreMouseEvents(true, { forward: true });
      w.on('show', () => Log.app.info('Floating: the wake button is on screen'));
      w.on('hide', () => Log.app.info('Floating: the wake button is hidden'));
    }
    w.webContents.on('did-fail-load', (_e, code, description) => Log.app.error(`Floating ${kind}: the page did not load (${code} ${description})`));
    const zoom = this.desk.scale;
    const load = (attempt: number) => {
      // A page that has not finished loading in 10 s is loaded again (a hidden window's first load
      // can stall on some Windows builds; the window shows meanwhile, transparent until it paints).
      const watchdog = setTimeout(() => {
        if (w.isDestroyed() || !w.webContents.isLoading() || attempt >= 3) return;
        Log.app.warn(`Floating ${kind}: the page is still loading after 10 s; loading it again`);
        w.webContents.stop();
        load(attempt + 1);
      }, 10_000);
      void w.loadFile(page, { query: { view: kind } })
        .catch((e) => Log.app.error(`Floating ${kind}: ${e?.message ?? e}`))
        .then(() => { clearTimeout(watchdog); if (!w.isDestroyed()) w.webContents.setZoomFactor(zoom); this.update(); });
    };
    load(1);
    w.on('closed', () => { if (kind === 'orb') this.orb = undefined; else this.tile = undefined; });
    return w;
  }

  /** Show or hide each window for the current state. */
  update() {
    if (!this.desktopModes) { this.orb?.hide(); this.tile?.hide(); return; }
    const awake = this.c.phase !== 'asleep';
    if (awake && !this.wasAwake) this.tileDismissed = false; // a new wake brings the tile back
    this.wasAwake = awake;
    // A full-screen app (a game, a video) is in front: nothing floats over it. While typing the
    // button steps aside, as the original's did (the keyboard needed the room).
    const resting = this.c.fullscreenApp;
    const typing = this.c.typing;
    const wa = this.desk.workArea, k = this.desk.scale;
    if (!this.orb || this.orb.isDestroyed()) this.orb = this.make('orb', orbBounds(wa, k));
    const pip = this.c.records.setting('pipEnabled') !== '0';
    const wantTile = pip && awake && !resting && !this.tileDismissed && this.c.desktopMode !== 'focus';
    if (wantTile && (!this.tile || this.tile.isDestroyed())) this.tile = this.make('tile', tileBounds(wa, k, this.savedTilePosition()));
    // Shown at once, loaded or not: the windows are transparent until their page paints.
    const show = (w: BrowserWindow | undefined, on: boolean) => {
      if (!w || w.isDestroyed()) return;
      if (on && !w.isVisible()) w.showInactive();
      else if (!on && w.isVisible()) w.hide();
    };
    show(this.orb, !resting && !typing);
    show(this.tile, wantTile);
    const orbOn = !resting && !typing;
    if (orbOn !== this.orbShown && this.orb && !this.orb.webContents.isLoading()) {
      this.orbShown = orbOn;
      Log.app.info(`Floating: the wake button ${orbOn ? 'shows' : `steps aside (${resting ? 'a full-screen app is in front' : 'typing'})`}`);
    }
    this.watchPointer(!!this.orb && !this.orb.isDestroyed() && !resting && !typing);
  }

  /** The screen changed: the button keeps its place by the work area's corner; the tile stays on screen. */
  place() {
    const wa = this.desk.workArea, k = this.desk.scale;
    if (this.orb && !this.orb.isDestroyed()) this.orb.setBounds(orbBounds(wa, k));
    if (this.tile && !this.tile.isDestroyed()) this.tile.setBounds(tileBounds(wa, k, this.savedTilePosition()));
  }

  /** For the desktop check: where the button is, whether it shows and takes clicks, and the pointer. */
  diagnostics() {
    const w = this.orb;
    return {
      visible: !!w && !w.isDestroyed() && w.isVisible(), takes: this.orbTakesPointer, watching: !!this.pointerTimer,
      bounds: w && !w.isDestroyed() ? w.getBounds() : null, cursor: screen.getCursorScreenPoint(),
      resting: this.c.fullscreenApp, typing: this.c.typing,
    };
  }

  /** The tile's switch in settings. */
  setPip(on: boolean) { if (on) this.tileDismissed = false; this.update(); }

  close() {
    this.watchPointer(false);
    for (const w of [this.orb, this.tile]) if (w && !w.isDestroyed()) w.destroy();
  }
}
