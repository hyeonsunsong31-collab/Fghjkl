// The 3D space (Space3D/SceneController.swift): objects made by voice or text, moved, scaled, rotated
// and recoloured, designed by the language model, exported, saved as the wallpaper, with undo and redo.
// The project document (SceneDocument) and its 100-step undo live in kyora-core with the original's
// code; meshes come from the original MeshGenerator; designs from the original DesignStudio (which asks
// the local language model for parts through `host.designer`). Every manipulation — voice, text, the
// command deck, the mouse, the hands — goes through here, so all of them share undo and persistence.
// The space is drawn by the hologram projection (the Three.js window, `view`), which rises out of the
// wallpaper's core in a burst of nano-particles.
import path from 'node:path';
import type { DetectedLanguage } from '../../shared/types';
import type { SceneDocumentJSON } from '../../shared/space';
import type { CoreAPI } from '../core/CoreAPI';
import { JarvisPaths } from '../paths';
import type { RecordKeeper } from '../memory/RecordKeeper';
import { Log } from '../support/log';
import type { HandGestureEvent, Point2 } from '../../shared/vision';

export type RenderStyle = 'auto' | 'hologram' | 'solid';
/** A model designed or revised by the language model: how many parts it has and what to say. */
export interface DesignOutcome { parts: number; report: string }

/** How the projection should take a change. */
export interface ShowOptions {
  /** Objects that just appeared (each rises in a small burst of particles while the space is open). */
  spawned?: string[];
  /** Frame every object afterwards (after commands add or clone objects). */
  frame?: boolean;
  /** Objects whose look changed (rebuilt rather than only moved). */
  rebuild?: string[];
}

/** The hologram projection as the space drives it. */
export interface SceneView {
  /** Show the scene document as it is now. */
  show(document: SceneDocumentJSON, options: ShowOptions): void;
  setRenderStyle(style: RenderStyle): void;
  resetCamera(): void;
  /** The projection as a PNG (for the wallpaper), or null when it could not be drawn. */
  snapshot(): Promise<Buffer | null>;
  /** Where the camera looks from (radians about the vertical axis): moves are camera-relative. */
  readonly azimuth: number;
  /** The objects as a binary glTF (GLB), or null when the space is not on screen. */
  glb?(): Promise<Buffer | null>;
  /** Hand tracking: what the hands did (grab, drag, two-hand scale and twist), where the view hit-tests it. */
  handEvents?(events: HandGestureEvent[]): void;
  /** Hand tracking: the fingertip dots (0…1 of the view, mirrored); `on` false when tracking stops. */
  handOverlay?(points: Point2[], on: boolean): void;
}

interface SceneChange { ok: boolean; ids: string[]; count: number; document: SceneDocumentJSON }

const EMPTY: SceneDocumentJSON = { name: 'Project', objects: [], selectedID: null };

export class SceneController {
  /** The projection, once its window runs. */
  view: SceneView | null = null;
  renderStyle: RenderStyle = 'auto';
  /** The style changed (the HUD's deck shows the other one). */
  onStyle?: (style: RenderStyle) => void;
  document: SceneDocumentJSON = EMPTY;
  private h: string | null = null;
  private opening?: Promise<void>;
  private saveTimer?: NodeJS.Timeout;
  /** The document changed (the projection's window shows it; the HUD counts it). */
  onChange?: (document: SceneDocumentJSON, options: ShowOptions) => void;

  constructor(private readonly core: CoreAPI | null = null, private readonly records: RecordKeeper | null = null) {}

  /** A projection can show the space (its window is wired): the space's commands are offered. */
  canShow = false;
  /** The space works when the core holds the project and a projection can show it. */
  get installed(): boolean { return this.core !== null && this.canShow; }

  private get projectFile(): string { return path.join(JarvisPaths.projects, 'current.json'); }

  /** Open the saved project (Projects/current.json, the iPad's format) in the core. */
  open(): Promise<void> {
    if (!this.core) return Promise.resolve();
    this.opening ??= (async () => {
      const r = await this.core!.call<{ h: string; document: SceneDocumentJSON; loaded: boolean }>('scene.open', { file: this.projectFile });
      this.h = r.h;
      this.document = r.document;
      const saved = this.records?.setting('renderStyle');
      if (saved === 'hologram' || saved === 'solid' || saved === 'auto') { this.renderStyle = saved; this.onStyle?.(saved); }
      if (r.loaded) Log.space.info(`3D project: ${r.document.objects.length} objects restored`);
    })().catch((e) => { Log.space.error(`3D project: ${e?.message ?? e}`); });
    return this.opening;
  }

  private async handle(): Promise<string> {
    await this.open();
    if (!this.h) throw new Error('the 3D project is not open');
    return this.h;
  }

  private async change(method: string, params: Record<string, unknown>, options: ShowOptions = {}): Promise<SceneChange> {
    const h = await this.handle();
    const r = await this.core!.call<SceneChange>(method, { h, ...params });
    this.document = r.document;
    if (r.ok) {
      this.view?.show(this.document, options);
      this.onChange?.(this.document, options);
      this.scheduleSave();
    }
    return r;
  }

  get objectCount(): number { return this.document.objects.length; }

  /** What is in the space, for the conversation's context (SceneDocument.summary). */
  get summary(): string {
    const objects = this.document.objects;
    if (!objects.length) return 'The 3D workspace is empty.';
    const items = objects.slice(-12).map((o, i) => `${i + 1}. ${o.color} ${o.shape === 'group' ? o.name : o.shape}${o.id === this.document.selectedID ? ' (selected)' : ''}`);
    return '3D workspace objects: ' + items.join('; ');
  }

  /** The scene document, saved with workflow checkpoints. */
  get documentJSON(): string { return JSON.stringify(this.document); }

  async restore(json: string) {
    const r = await this.change('scene.restore', { json }, { frame: true });
    if (r.ok) this.view?.show(this.document, { frame: true });
  }

  // MARK: Commands ---------------------------------------------------------------------------------------

  async create(shape: string, color: string | null, count: number, sizeFactor: number, text: string | null): Promise<string[]> {
    const r = await this.change('scene.add', { shape, color: color ?? 'cyan', count, sizeFactor, text: text ?? undefined }, {});
    this.view?.show(this.document, { spawned: r.ids, frame: true });
    return r.ids;
  }

  async setRenderStyle(style: RenderStyle) {
    this.renderStyle = style;
    this.records?.setSetting('renderStyle', style);
    this.view?.setRenderStyle(style);
    this.onStyle?.(style);
  }

  async clone(params: Record<string, string>, count: number): Promise<string[]> {
    const r = await this.change('scene.clone', { params, count }, {});
    if (r.ok) this.view?.show(this.document, { spawned: r.ids, frame: true });
    return r.ok ? r.ids : [];
  }

  async delete(params: Record<string, string>): Promise<number> {
    const r = await this.change('scene.delete', { params });
    return r.ok ? r.count : 0;
  }

  async clear() { await this.change('scene.clear', {}); }

  async select(params: Record<string, string>): Promise<boolean> {
    return (await this.change('scene.select', { params })).ok;
  }

  async selectID(id: string | null): Promise<boolean> {
    return (await this.change('scene.select', id ? { id } : { clear: true })).ok;
  }

  /** Camera-relative moves: "left" is the viewer's left wherever the camera looks from. */
  async move(params: Record<string, string>, direction: string, amount: number): Promise<boolean> {
    return (await this.change('scene.move', { params, direction, amount, azimuth: this.view?.azimuth ?? 0 })).ok;
  }

  async scale(params: Record<string, string>, factor: number): Promise<boolean> {
    return (await this.change('scene.scale', { params, factor })).ok;
  }

  async rotate(params: Record<string, string>, degrees: number, axis: string): Promise<boolean> {
    return (await this.change('scene.rotate', { params, degrees, axis })).ok;
  }

  async recolor(params: Record<string, string>, color: string): Promise<boolean> {
    const r = await this.change('scene.recolor', { params, color });
    if (r.ok) this.view?.show(this.document, { rebuild: r.ids });
    return r.ok;
  }

  async undo(): Promise<boolean> { return (await this.change('scene.undo', {}, { rebuild: ['*'] })).ok; }
  async redo(): Promise<boolean> { return (await this.change('scene.redo', {}, { rebuild: ['*'] })).ok; }

  // MARK: Direct manipulation (pointer, touch, hands) -----------------------------------------------------

  /** A drag, a twist or a two-hand gesture begins: one undo step for all of it. */
  async beginManipulation() { await this.core?.call('scene.checkpoint', { h: await this.handle() }); }

  /** One step of a manipulation, in the projection's own words (drag to a point, scale by, rotate by…). */
  async manipulate(id: string, kind: 'drag' | 'scaleBy' | 'scaleTo' | 'rotateBy' | 'rotationY', value: { position?: number[]; factor?: number; scale?: number[]; degrees?: number }) {
    const h = await this.handle();
    const r = await this.core!.call<SceneChange>('scene.transform', { h, id, kind, ...value });
    this.document = r.document;
    this.onChange?.(this.document, {});
    this.scheduleSave();
    return r;
  }

  // MARK: Design (the language model builds models from parts) --------------------------------------------

  /** "Design a sports car": DesignStudio (the parametric library, the language model, or both). */
  async design(request: string, description: string | null, language: DetectedLanguage): Promise<DesignOutcome> {
    const r = await this.core!.call<DesignResult>('design.design', { request, description: description ?? undefined, korean: language === 'ko' });
    const made = await this.change('scene.addComposite', { spec: r.spec, design: r.design ?? undefined }, {});
    this.view?.show(this.document, { spawned: made.ids, frame: true });
    this.logDesign('Design', r);
    return { parts: r.parts, report: r.report };
  }

  /** "Make the wheels gold": the last designed model (or the selected one), revised where it stands. */
  async refine(request: string, language: DetectedLanguage): Promise<DesignOutcome> {
    const target = await this.core!.call<{ id?: string; design?: string }>('scene.designTarget', { h: await this.handle() });
    if (!target.id || !target.design) return this.design(request, null, language);
    const r = await this.core!.call<DesignResult>('design.refine', { request, korean: language === 'ko', base: target.design });
    await this.change('scene.replaceDesign', { id: target.id, spec: r.spec, design: r.design ?? undefined }, { rebuild: [target.id], frame: true });
    this.logDesign('Refined design', r);
    return { parts: r.parts, report: r.report };
  }

  hasDesignTarget(): boolean {
    const sel = this.document.objects.find((o) => o.id === this.document.selectedID);
    return !!(sel?.design ?? this.document.objects.some((o) => o.design));
  }

  /** Diagnostics only (no user words): what was designed and how faithfully. */
  private logDesign(label: string, r: DesignResult) {
    Log.space.info(`${label}: ${r.subject} via ${r.source} parts=${r.parts} missing=[${r.unhandled.join(',')}]`);
  }

  // MARK: Export and the wallpaper ------------------------------------------------------------------------

  /** OBJ (every part placed as it stands) and the scene document; the files written. */
  async export(baseName = 'jarvis-model'): Promise<string[]> {
    const h = await this.handle();
    const stamp = Math.floor(Date.now() / 1000);
    const obj = path.join(JarvisPaths.exports, `${baseName}-${stamp}.obj`);
    const written: string[] = [];
    try {
      await this.core!.call('scene.exportOBJ', { h, file: obj });
      written.push(obj);
    } catch (e: any) {
      Log.space.error(`OBJ export failed: ${e?.message ?? e}`);
      return [];
    }
    // GLB (the PC's counterpart of the iPad's USDZ): while the space is on screen, with its real materials.
    const glb = await this.view?.glb?.().catch(() => null);
    if (glb) {
      const file = path.join(JarvisPaths.exports, `${baseName}-${stamp}.glb`);
      const fs = await import('node:fs');
      fs.writeFileSync(file, glb);
      written.push(file);
    }
    const json = path.join(JarvisPaths.exports, `${baseName}-${stamp}.jarvis.json`);
    try {
      await this.core!.call('scene.save', { h, file: json });
      written.push(json);
    } catch { /* the OBJ is the export */ }
    return written;
  }

  /** The space as the desktop wallpaper: the PNG written, null when nothing could be captured, or why it failed. */
  async saveWallpaper(runID: string | null): Promise<string | null | Error> {
    if (!this.view) return new Error('the 3D space is not open');
    const png = await this.view.snapshot();
    if (!png) return null;
    const file = path.join(JarvisPaths.exports, `kyora-space-${Math.floor(Date.now() / 1000)}.png`);
    const fs = await import('node:fs');
    fs.writeFileSync(file, png);
    this.records?.registerArtifact(file, runID, '3D space wallpaper');
    try {
      const { DesktopHelper } = await import('../platform/DesktopHelper');
      if (DesktopHelper.available) await DesktopHelper.call('wallpaper.set', { path: file }, 15_000);
    } catch (e: any) {
      return new Error(e?.message ?? String(e));
    }
    return file;
  }

  resetCamera() { this.view?.resetCamera(); }

  /** JarvisController.handleHandEvents: the view finds what the hands point at (the reticle, a grab, two
   *  hands scaling and turning) and moves it through this controller (manipulate), as the mouse does. */
  handleHandEvents(events: HandGestureEvent[]) { this.view?.handEvents?.(events); }

  /** The hand overlay's fingertip dots. */
  showHands(points: Point2[], on: boolean) { this.view?.handOverlay?.(points, on); }

  // MARK: Persistence ------------------------------------------------------------------------------------

  private scheduleSave() {
    clearTimeout(this.saveTimer);
    this.saveTimer = setTimeout(() => { void this.save(); }, 600);
  }

  async save() {
    if (!this.h || !this.core) return;
    await this.core.call('scene.save', { h: this.h, file: this.projectFile }).catch((e) => Log.space.error(`3D project save: ${e?.message ?? e}`));
  }
}

interface DesignResult {
  spec: unknown; design?: string; report: string; parts: number; source: string; subject: string; unhandled: string[];
}
