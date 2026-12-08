// The 3D space (Space3D/SceneController.swift): objects made by voice or text, moved, scaled,
// rotated and recoloured, designed by the language model, exported, saved as the wallpaper, with
// undo and redo. On the PC the scene document and its meshes are the original Core's (SceneDocument,
// MeshGenerator, the 3D designer), and the space appears as a transparent hologram projection above
// every window, rising out of the wallpaper's core in a burst of nano-particles. The projection
// arrives with the 3D-space update; until then (`view` unset) the space holds nothing, every change
// reports that nothing was done, and the commands say why (support/Features.ts).
import type { DetectedLanguage } from '../../shared/types';
import type { HandGestureEvent } from './HandTrackingService';

export type RenderStyle = 'hologram' | 'solid';
/** A model designed or revised by the language model: how many parts it has and what to say. */
export interface DesignOutcome { parts: number; report: string }

/** The hologram projection (the Three.js window) as the space drives it. */
export interface SceneView {
  /** Show the scene document (JSON) as it is now. */
  show(documentJSON: string): void;
  setRenderStyle(style: RenderStyle): void;
  resetCamera(): void;
  /** The projection as a PNG (for the wallpaper). */
  snapshot(): Promise<Buffer | null>;
}

export class SceneController {
  /** The projection, once installed. */
  view: SceneView | null = null;
  renderStyle: RenderStyle = 'hologram';

  get installed(): boolean { return this.view !== null; }

  get objectCount(): number { return 0; }
  /** What is in the space, for the conversation's context. */
  get summary(): string { return ''; }
  /** The scene document, saved with workflow checkpoints. */
  get documentJSON(): string { return ''; }

  async create(_shape: string, _color: string | null, _count: number, _sizeFactor: number, _text: string | null): Promise<string[]> { return []; }
  async setRenderStyle(style: RenderStyle) { this.renderStyle = style; this.view?.setRenderStyle(style); }
  async clone(_params: Record<string, string>, _count: number): Promise<string[]> { return []; }
  async delete(_params: Record<string, string>): Promise<number> { return 0; }
  async clear() { /* nothing in the space */ }
  async select(_params: Record<string, string>): Promise<boolean> { return false; }
  async move(_params: Record<string, string>, _direction: string, _amount: number): Promise<boolean> { return false; }
  async scale(_params: Record<string, string>, _factor: number): Promise<boolean> { return false; }
  async rotate(_params: Record<string, string>, _degrees: number, _axis: string): Promise<boolean> { return false; }
  async recolor(_params: Record<string, string>, _color: string): Promise<boolean> { return false; }
  async undo(): Promise<boolean> { return false; }
  async redo(): Promise<boolean> { return false; }
  /** OBJ, GLB and the scene document; the files written. */
  async export(): Promise<string[]> { return []; }
  /** The space as the desktop wallpaper: the PNG written, null when nothing could be captured, or why it failed. */
  async saveWallpaper(_runID: string | null): Promise<string | null | Error> {
    return new Error(this.notInstalledText(false));
  }
  resetCamera() { this.view?.resetCamera(); }

  /** "Design a sports car" — the language model designs the parts (GeneratedModelSpec). */
  async design(_request: string, _description: string | null, language: DetectedLanguage): Promise<DesignOutcome> {
    return { parts: 0, report: this.notInstalledText(language === 'ko') };
  }
  /** "Make the wheels gold" — the last designed model, revised. */
  async refine(_request: string, language: DetectedLanguage): Promise<DesignOutcome> {
    return { parts: 0, report: this.notInstalledText(language === 'ko') };
  }
  hasDesignTarget(): boolean { return false; }

  handleHandEvents(_events: HandGestureEvent[]) { /* nothing to grab */ }

  private notInstalledText(korean: boolean): string {
    return korean ? '3D 공간은 아직 이 PC 버전에 들어 있지 않습니다. 다음 업데이트에서 제공됩니다.'
      : "The 3D space isn't in this PC build yet, sir. It arrives with the next update.";
  }
}
