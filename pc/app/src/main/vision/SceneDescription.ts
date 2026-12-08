// One look through the camera or at the shared screen, ready to be described in either language.
// The sentences are the original Core's (SceneSummary.sentence / readOut / fingerAnswer / colorAnswer).
import type { CoreAPI, SceneSummary } from '../core/CoreAPI';

export class SceneDescription {
  constructor(private readonly core: CoreAPI, readonly scene: SceneSummary) {}

  get barcodes(): string[] { return this.scene.barcodes; }
  /** "I can see a person holding a cup, sir." */
  sentence(korean: boolean): Promise<string> { return this.core.sceneSentence(this.scene, korean); }
  /** The text in view, read out. */
  readOut(korean: boolean): Promise<string> { return this.core.sceneReadOut(this.scene, korean); }
  /** "You're holding up three fingers." */
  fingerAnswer(korean: boolean): Promise<string> { return this.core.sceneFingerAnswer(this.scene, korean); }
  /** The main colours in view. */
  colorAnswer(korean: boolean): Promise<string> { return this.core.sceneColorAnswer(this.scene, korean); }
}
