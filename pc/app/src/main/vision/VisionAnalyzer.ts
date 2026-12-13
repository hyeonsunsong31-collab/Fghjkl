// Understanding a picture into the iPad's SceneSummary (VisionEngine.analyze): the camera page's models
// (objects, the scene, faces, hands, codes, colour samples), the text reader (PP-OCRv5, Korean and
// English), and the original Core for the rest (raised fingers: FingerCounter; colour names and
// brightness: SceneSummary.colorName). Used for camera frames, shared screens and attached pictures.
import { nativeImage } from 'electron';
import type { CoreAPI, SceneSummary } from '../core/CoreAPI';
import { emptyScene } from '../core/CoreAPI';
import type { FrameAnalysis } from '../../shared/vision';
import { Log } from '../support/log';
import { sceneWords } from './labels';
import type { OcrProcess } from './OcrProcess';
import type { SceneAnalyzer } from './types';
import type { VisionHub } from './VisionHub';

/** How large the text reader looks: a camera frame needs less than a full screen of small text. */
const READ_SIDE: Record<SceneSummary['source'], number> = { camera: 1280, screen: 2048, image: 2048 };

export class VisionAnalyzer implements SceneAnalyzer {
  private ocrFailures = 0;

  constructor(private readonly hub: VisionHub, private readonly ocr: OcrProcess, private readonly core: CoreAPI) {
    // Live vision: each look at the camera becomes a SceneSummary for the camera service.
    hub.assemble = (analysis, jpeg) => this.summary(analysis, jpeg, 'camera');
  }

  /** A picture (a data URL: a screen capture, an attached photo) understood. */
  async analyze(imageDataURL: string, source: SceneSummary['source']): Promise<SceneSummary> {
    const m = /^data:([^;,]+);base64,(.+)$/s.exec(imageDataURL);
    if (!m) return emptyScene(source);
    const bytes = Buffer.from(m[2], 'base64');
    const [analysis, text] = await Promise.all([
      this.hub.analyzePicture(new Uint8Array(bytes), m[1]).catch((e) => { Log.vision.error(`Vision: the models could not look (${e?.message ?? e})`); return null; }),
      this.readText(nativeImage.createFromBuffer(bytes), source),
    ]);
    return this.assembled(analysis, text, source);
  }

  /** A look at the camera (the page's analysis and the frame as a JPEG) understood. */
  async summary(analysis: FrameAnalysis, jpeg: string | null, source: SceneSummary['source']): Promise<SceneSummary> {
    const text = jpeg ? await this.readText(nativeImage.createFromDataURL(jpeg), source) : [];
    return this.assembled(analysis, text, source);
  }

  /** VisionEngine.run's text: lines in reading order (none when the text models are not downloaded). */
  private async readText(image: Electron.NativeImage, source: SceneSummary['source']): Promise<string[]> {
    if (image.isEmpty() || !this.ocr.installed) return [];
    try {
      let picture = image;
      const { width, height } = picture.getSize();
      const side = READ_SIDE[source];
      if (Math.max(width, height) > side) {
        const k = side / Math.max(width, height);
        picture = picture.resize({ width: Math.round(width * k), height: Math.round(height * k), quality: 'better' });
      }
      const size = picture.getSize();
      // Electron's bitmaps are BGRA on Windows and Linux.
      const lines = await this.ocr.read({ width: size.width, height: size.height, data: new Uint8Array(picture.toBitmap()), order: 'bgra' }, { maxSide: side });
      this.ocrFailures = 0;
      return lines.map((l) => l.text);
    } catch (e: any) {
      if (this.ocrFailures++ < 3) Log.vision.error(`Vision: reading text failed (${e?.message ?? e})`);
      return [];
    }
  }

  private async assembled(analysis: FrameAnalysis | null, textLines: string[], source: SceneSummary['source']): Promise<SceneSummary> {
    const s = emptyScene(source);
    s.textLines = textLines;
    if (!analysis) return s;
    // On a screen the object detector sees things in icons and drawings: only its surest finds count.
    const words = sceneWords(analysis.objects, analysis.classes, source === 'screen' ? 0.75 : 0.3);
    s.labels = words.labels;
    s.people = words.people;
    s.animals = words.animals;
    s.faces = analysis.faces;
    s.barcodes = analysis.barcodes;
    s.hands = analysis.hands.length;
    try {
      if (analysis.hands.length) s.fingers = (await this.core.fingers(analysis.hands)).total;
      if (analysis.rgb.length) {
        const p = await this.core.palette(analysis.rgb);
        s.colors = p.colors;
        s.brightness = p.brightness;
      }
    } catch (e: any) {
      Log.vision.error(`Vision: the core could not count fingers or name colours (${e?.message ?? e})`);
    }
    return s;
  }
}
