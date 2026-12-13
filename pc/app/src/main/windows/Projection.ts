// The 3D space on the screen (the iPad's ProjectSpaceView), as the space controller's view:
//
// - floating (the default): a transparent window above every app. The hologram — the stage, the
//   objects, the command deck — floats over whatever is behind it; the window takes the pointer only
//   over those (its page sends a coarse map of where they are, the main process checks the pointer
//   against it, as for the floating wake button), so the rest of the screen stays usable.
// - pinned ("바탕화면에 고정해" / "pin it to the desktop", and always while the HUD is an ordinary
//   window): the space is the background of the desktop's HUD, under its status bar, deck and chat,
//   exactly as on the iPad.
//
// Opening it, the projection rises out of the wallpaper's core in a burst of nano-particles; closing it,
// it sinks back in (the space's page draws both).
import { BrowserWindow, ipcMain, screen, type Rectangle } from 'electron';
import { IPC, type SpaceAct, type SpaceCommand, type SpaceReport, type SpaceShow } from '../../shared/ipc';
import type { MeshBuffers, SceneDocumentJSON, Vec3 } from '../../shared/space';
import type { DetectedLanguage } from '../../shared/types';
import type { HandGestureEvent, Point2 } from '../../shared/vision';
import type { JarvisController } from '../agent/JarvisController';
import type { CoreAPI } from '../core/CoreAPI';
import { floats } from '../core/KyoraCore';
import type { RenderStyle, SceneView, ShowOptions } from '../space/SceneController';
import { Log } from '../support/log';
import type { DesktopWindows } from './DesktopWindows';

/** "Pin it to the desktop" / "let it float again", in Korean or English. */
export function pinCommand(text: string): 'pin' | 'float' | null {
  const t = text.trim().toLowerCase();
  if (/(고정\s*(해제|풀어|풀기)|다시\s*(띄워|떠오르게|띄우)|위에\s*띄워|unpin|float (it |the (3d )?space |the hologram )?(again|above|on top))/.test(t)) return 'float';
  if (/(바탕\s*화면에\s*(고정|붙여|놔|넣어)|배경(화면)?에\s*고정|pin (it |the (3d )?space |the hologram )?(to|on|in) the desktop|pin the (3d )?space)/.test(t)) return 'pin';
  return null;
}

export class ProjectionHost implements SceneView {
  private win?: BrowserWindow;
  private ready = false;
  private pendingEnter = false;
  private mask: { cols: number; rows: number; cells: string } | null = null;
  private takes = false;
  private pointerTimer?: NodeJS.Timeout;
  private snapshots = new Map<number, (dataURL: string | null) => void>();
  private glbs = new Map<number, (base64: string | null) => void>();
  private nextSnapshot = 1;
  private exitTimer?: NodeJS.Timeout;
  azimuth = 0;

  /** For the CI's desktop check: the floating window is up, and its page said where it takes the pointer. */
  get windowShown(): boolean { return !!this.win && !this.win.isDestroyed() && this.win.isVisible(); }
  get pointerMap(): number { return this.mask ? [...this.mask.cells].filter((c) => c === '1').length : 0; }

  constructor(private readonly c: JarvisController, private readonly desk: DesktopWindows, private readonly api: CoreAPI) {
    c.scene.view = this;
    c.scene.canShow = true;
    c.scene.onStyle = (style) => { c.renderStyle = style; };
    c.renderStyle = c.scene.renderStyle;
    const deskWindows = desk.extraWindows;
    desk.extraWindows = () => [...deskWindows(), ...(this.win && !this.win.isDestroyed() ? [this.win] : [])];

    ipcMain.handle(IPC.spaceMesh, async (_e, r: { shape: string; size: Vec3; param: number }) => this.mesh(r.shape, r.size, r.param));
    ipcMain.handle(IPC.spaceAct, async (_e, a: SpaceAct) => this.act(a));
    ipcMain.on(IPC.spaceReport, (e, r: SpaceReport) => {
      if (e.sender !== this.target()) return;
      if ('azimuth' in r) this.azimuth = r.azimuth;
      else if ('snapshot' in r) { this.snapshots.get(r.snapshot)?.(r.dataURL); this.snapshots.delete(r.snapshot); }
      else if ('glb' in r) { this.glbs.get(r.glb)?.(r.base64); this.glbs.delete(r.glb); }
      else if ('mask' in r) this.mask = r.mask;
      else if ('ready' in r) this.pageReady();
      else if ('exited' in r) this.finishExit();
    });
    c.on('state', (patch: Record<string, unknown>) => {
      if ('spaceOpen' in patch) { if (patch.spaceOpen) void this.open(); else this.close(); }
    });
    c.pcCommands = async (text, language) => this.command(text, language);
  }

  // MARK: Where the space is shown -------------------------------------------------------------------

  /** Pinned in the HUD: by request, or whenever the HUD is an ordinary window (development, tests). */
  private get pinned(): boolean { return this.c.spacePinned || this.desk.mode === 'window' || this.desk.mode === 'starting'; }

  private target(): Electron.WebContents | null {
    if (this.pinned) return this.desk.hud && !this.desk.hud.isDestroyed() ? this.desk.hud.webContents : null;
    return this.win && !this.win.isDestroyed() ? this.win.webContents : null;
  }

  private send(channel: string, value: unknown) { this.target()?.send(channel, value); }

  private command(text: string, language: DetectedLanguage): string | null {
    const which = pinCommand(text);
    if (!which) return null;
    const ko = language === 'ko';
    this.setPinned(which === 'pin');
    if (!this.c.spaceOpen) this.c.setSpaceOpen(true);
    return which === 'pin'
      ? (ko ? '3D 공간을 바탕화면에 고정했습니다.' : 'The 3D space is pinned to the desktop, sir.')
      : (ko ? '3D 공간을 다시 다른 창 위에 띄웠습니다.' : 'The 3D space floats above your windows again, sir.');
  }

  /** Move the space between the floating window and the desktop's HUD (its page starts afresh there). */
  setPinned(on: boolean) {
    if (this.c.spacePinned === on) return;
    const open = this.c.spaceOpen;
    if (open) this.hideWindow();
    this.ready = false;
    this.c.spacePinned = on;
    this.c.records.setSetting('spacePinned', on ? '1' : '0');
    Log.space.info(`3D space ${on ? 'pinned to the desktop' : 'floating above other apps'}`);
    if (open) void this.open(false);
  }

  // MARK: Opening and closing ------------------------------------------------------------------------

  async open(particles = true) {
    clearTimeout(this.exitTimer);
    this.pendingEnter = particles;
    this.c.spaceShown = true;
    if (this.pinned) {
      // The HUD mounts the space as its background; its page says when it is ready.
      if (this.ready) this.pageReady();
      return;
    }
    const w = this.ensureWindow();
    if (this.ready) this.pageReady();
    else if (!w.webContents.isLoading()) w.webContents.reload();
  }

  close() {
    if (!this.c.spaceShown) return;
    const to = this.corePoint();
    const target = this.target();
    if (!target) { this.finishExit(); return; }
    void to.then((p) => this.sendCommand({ op: 'exit', to: p ?? undefined }));
    // Whatever happens to the page, the space is gone in two seconds.
    this.exitTimer = setTimeout(() => this.finishExit(), 2000);
  }

  private finishExit() {
    clearTimeout(this.exitTimer);
    if (this.c.spaceOpen) return; // reopened meanwhile
    this.hideWindow();
    this.c.spaceShown = false;
    if (this.pinned) this.ready = false; // the HUD takes the space away
  }

  private hideWindow() {
    this.watchPointer(false);
    if (this.win && !this.win.isDestroyed()) this.win.hide();
  }

  private pageReady() {
    this.ready = true;
    this.show(this.c.scene.document, { frame: true });
    this.sendCommand({ op: 'style', style: this.c.scene.renderStyle });
    if (!this.pinned && this.win && !this.win.isDestroyed()) {
      this.win.showInactive();
      this.watchPointer(true);
    }
    if (this.pendingEnter) {
      this.pendingEnter = false;
      void this.corePoint().then((from) => this.sendCommand({ op: 'enter', from: from ?? undefined }));
    }
  }

  private ensureWindow(): BrowserWindow {
    if (this.win && !this.win.isDestroyed()) return this.win;
    const { preload, page, webPreferences } = this.desk.pageOptions;
    const bounds = this.desk.workArea;
    const w = new BrowserWindow({
      ...bounds, show: false, frame: false, transparent: true, resizable: false, movable: false, minimizable: false, maximizable: false,
      fullscreenable: false, skipTaskbar: true, alwaysOnTop: true, hasShadow: false, focusable: true, title: 'Kyora 3D',
      backgroundColor: '#00000000', webPreferences: { ...webPreferences, preload },
    });
    w.setAlwaysOnTop(true, 'floating');
    w.setIgnoreMouseEvents(true, { forward: true });
    w.webContents.setWindowOpenHandler(() => ({ action: 'deny' }));
    w.webContents.on('will-navigate', (e) => e.preventDefault());
    w.webContents.on('did-start-loading', () => { this.ready = false; });
    const zoom = this.desk.scale;
    void w.loadFile(page, { query: { view: 'space' } }).then(() => w.webContents.setZoomFactor(zoom));
    w.on('closed', () => { if (this.win === w) { this.win = undefined; this.ready = false; } });
    screen.on('display-metrics-changed', () => { if (!w.isDestroyed()) w.setBounds(this.desk.workArea); });
    this.win = w;
    return w;
  }

  /** Where the wallpaper's core is, in the space page's own coordinates (the particles start there). */
  private async corePoint(): Promise<{ x: number; y: number } | null> {
    try {
      const hud = this.desk.hud;
      const r = await hud.webContents.executeJavaScript(
        "(() => { const r = document.querySelector('[data-kyora-core]')?.getBoundingClientRect(); return r ? { x: r.x + r.width / 2, y: r.y + r.height / 2 } : null; })()",
      ) as { x: number; y: number } | null;
      if (!r) return null;
      if (this.pinned) return r;
      const hb = hud.getContentBounds(), hz = hud.webContents.getZoomFactor();
      const dip = { x: hb.x + r.x * hz, y: hb.y + r.y * hz };
      const w = this.win;
      if (!w || w.isDestroyed()) return null;
      const wb = w.getContentBounds(), wz = w.webContents.getZoomFactor();
      return { x: (dip.x - wb.x) / wz, y: (dip.y - wb.y) / wz };
    } catch { return null; }
  }

  /** While the space floats: it takes the pointer only over its stage, objects, deck and menus. */
  private watchPointer(on: boolean) {
    if (!on) { clearInterval(this.pointerTimer); this.pointerTimer = undefined; this.takes = false; return; }
    if (this.pointerTimer) return;
    this.pointerTimer = setInterval(() => {
      const w = this.win;
      if (!w || w.isDestroyed() || !w.isVisible()) return;
      const m = this.mask;
      const b: Rectangle = w.getContentBounds();
      const p = screen.getCursorScreenPoint();
      let take = false;
      if (m && p.x >= b.x && p.y >= b.y && p.x < b.x + b.width && p.y < b.y + b.height) {
        const col = Math.min(m.cols - 1, Math.floor((p.x - b.x) / b.width * m.cols));
        const row = Math.min(m.rows - 1, Math.floor((p.y - b.y) / b.height * m.rows));
        take = m.cells.charCodeAt(row * m.cols + col) === 49; // '1'
      }
      if (take === this.takes) return;
      this.takes = take;
      w.setIgnoreMouseEvents(!take, { forward: true });
    }, 40);
  }

  // MARK: SceneView ------------------------------------------------------------------------------------

  show(document: SceneDocumentJSON, options: ShowOptions) {
    if (!this.ready) return;
    const show: SpaceShow = { document, style: this.c.scene.renderStyle, rebuild: options.rebuild, spawned: options.spawned, frame: options.frame };
    this.send(IPC.spaceShow, show);
  }

  setRenderStyle(style: RenderStyle) { this.sendCommand({ op: 'style', style }); }
  resetCamera() { this.sendCommand({ op: 'resetCamera' }); }
  handEvents(events: HandGestureEvent[]) { if (this.ready) this.sendCommand({ op: 'hands', events }); }
  handOverlay(points: Point2[], on: boolean) { if (this.ready) this.sendCommand({ op: 'handOverlay', points, on }); }

  private sendCommand(command: SpaceCommand) { this.send(IPC.spaceCommand, command); }

  async snapshot(): Promise<Buffer | null> {
    if (!this.ready) return null;
    const id = this.nextSnapshot++;
    const url = await new Promise<string | null>((resolve) => {
      this.snapshots.set(id, resolve);
      this.sendCommand({ op: 'snapshot', id });
      setTimeout(() => { if (this.snapshots.delete(id)) resolve(null); }, 5000);
    });
    const m = url ? /^data:image\/png;base64,(.+)$/.exec(url) : null;
    return m ? Buffer.from(m[1], 'base64') : null;
  }

  /** The objects as a binary glTF, drawn by the space's page (null while it is not showing). */
  async glb(): Promise<Buffer | null> {
    if (!this.ready) return null;
    const id = this.nextSnapshot++;
    const b64 = await new Promise<string | null>((resolve) => {
      this.glbs.set(id, resolve);
      this.sendCommand({ op: 'glb', id });
      setTimeout(() => { if (this.glbs.delete(id)) resolve(null); }, 15_000);
    });
    return b64 ? Buffer.from(b64, 'base64') : null;
  }

  // MARK: The page's requests --------------------------------------------------------------------------

  private async mesh(shape: string, size: Vec3, param: number): Promise<MeshBuffers> {
    const r = await this.api.call<any>('mesh.generate', { shape, size, param, segments: 40 });
    const u32 = (b: Uint8Array) => new Uint32Array(b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength));
    return { positions: floats(r.positions).slice(), normals: floats(r.normals).slice(), uvs: floats(r.uvs).slice(), indices: u32(r.indices) };
  }

  private async act(a: SpaceAct): Promise<unknown> {
    const scene = this.c.scene;
    const ko = this.c.currentLanguage === 'ko';
    switch (a.op) {
      case 'select': await scene.selectID(a.id); return true;
      case 'begin': await scene.beginManipulation(); return true;
      case 'drag': await scene.manipulate(a.id, 'drag', { position: a.position }); return true;
      case 'end': return true;
      case 'scaleBy': await scene.manipulate(a.id, 'scaleBy', { factor: a.factor }); this.show(scene.document, {}); return true;
      case 'rotateBy': await scene.manipulate(a.id, 'rotateBy', { degrees: a.degrees }); this.show(scene.document, {}); return true;
      // Two hands: the page already shows the object as the hands hold it; the core keeps the same.
      case 'scaleTo': await scene.manipulate(a.id, 'scaleTo', { scale: a.scale }); return true;
      case 'rotationY': await scene.manipulate(a.id, 'rotationY', { degrees: a.degrees }); return true;
      case 'context':
        // RootView.contextAction: select it, then the same path as voice and text.
        await scene.selectID(a.id);
        if (a.action === 'clone') this.c.submit(ko ? '복제해' : 'clone it', 'button');
        else if (a.action === 'delete') this.c.submit(ko ? '삭제해' : 'delete it', 'button');
        else if (a.action.startsWith('color:')) await scene.recolor({ target: 'current' }, a.action.slice(6));
        return true;
      case 'close': this.c.setSpaceOpen(false); return true;
    }
    return false;
  }
}
