// The two text networks (PP-OCRv5's detector and the Korean recogniser), run with onnxruntime: on the
// graphics card through DirectML on Windows when it works, on the processor otherwise. Kyora runs this
// in a utility process (ocrWorker.ts), so reading a page never holds up the rest of the app; the tests
// run it in place.
import fs from 'node:fs';
import { ctcCharacters, ctcDecode, detectBoxes, detectorInput, detectorSize, boxRatio, readingOrder, recogniserInput, REC_HEIGHT, type Picture, type ReadLine } from './ocr';

export type OcrProvider = 'cpu' | 'dml';

export interface OcrModels { detector: string; recogniser: string; characters: string }

/** Read pictures: the box-finding threshold, the smallest confidence kept, and how large the detector
 *  looks (camera frames need less than a full screen of small text). */
export interface ReadOptions { maxSide?: number; minScore?: number }

type Ort = typeof import('onnxruntime-node');

export class InProcessOcrRunner {
  private ort?: Ort;
  private det?: import('onnxruntime-node').InferenceSession;
  private rec?: import('onnxruntime-node').InferenceSession;
  private characters: string[] = [];
  provider: OcrProvider = 'cpu';
  /** The graphics adapter DirectML reads on. */
  deviceId = 0;

  get ready(): boolean { return !!this.det && !!this.rec; }

  async open(models: OcrModels, provider: OcrProvider, threads: number): Promise<OcrProvider> {
    this.ort ??= await import('onnxruntime-node');
    const ort = this.ort;
    this.characters = ctcCharacters(fs.readFileSync(models.characters, 'utf8'));
    const cpu = { executionProviders: ['cpu'], graphOptimizationLevel: 'all' as const, logSeverityLevel: 3 as const, intraOpNumThreads: threads };
    // DirectML runs without memory patterns, one node after another (as onnxruntime requires).
    const dml = (deviceId: number) => ({
      executionProviders: [{ name: 'dml' as const, deviceId }], graphOptimizationLevel: 'all' as const, logSeverityLevel: 3 as const,
      enableMemPattern: false, executionMode: 'sequential' as const,
    });
    if (provider === 'dml') {
      // A laptop has two graphics adapters (the processor's and the NVIDIA card): the faster one reads.
      let best: { deviceId: number; ms: number } | null = null;
      const probe = new ort.Tensor('float32', new Float32Array(3 * 640 * 640), [1, 3, 640, 640]);
      for (const deviceId of [0, 1, 2]) {
        let session: import('onnxruntime-node').InferenceSession | undefined;
        try {
          session = await ort.InferenceSession.create(models.detector, dml(deviceId));
          await session.run({ [session.inputNames[0]]: probe });
          const began = performance.now();
          for (let i = 0; i < 3; i++) await session.run({ [session.inputNames[0]]: probe });
          const ms = (performance.now() - began) / 3;
          if (!best || ms < best.ms) best = { deviceId, ms };
        } catch {
          if (deviceId > 0) break; // no such adapter
        } finally {
          await session?.release().catch(() => undefined);
        }
      }
      if (best) {
        try {
          this.det = await ort.InferenceSession.create(models.detector, dml(best.deviceId));
          this.rec = await ort.InferenceSession.create(models.recogniser, dml(best.deviceId));
          this.provider = 'dml';
          this.deviceId = best.deviceId;
          // A first read through the graphics card proves it (a driver can accept the model and then fail).
          await this.read({ width: 64, height: 32, data: new Uint8Array(64 * 32 * 4).fill(255), order: 'rgba' });
          return 'dml';
        } catch {
          await this.close();
        }
      }
    }
    this.det = await ort.InferenceSession.create(models.detector, cpu);
    this.rec = await ort.InferenceSession.create(models.recogniser, cpu);
    this.provider = 'cpu';
    return 'cpu';
  }

  async read(p: Picture, options: ReadOptions = {}): Promise<ReadLine[]> {
    const ort = this.ort!, det = this.det!, rec = this.rec!;
    const size = detectorSize(p.width, p.height, options.maxSide ?? 1280);
    const input = new ort.Tensor('float32', detectorInput(p, size), [1, 3, size.height, size.width]);
    const out = await det.run({ [det.inputNames[0]]: input });
    const map = out[det.outputNames[0]];
    const [, , mh, mw] = map.dims as number[];
    const boxes = detectBoxes(map.data as Float32Array, mw, mh, p.width, p.height);
    if (!boxes.length) return [];
    // Similar widths batched together (less padding to read), eight at a time.
    const order = boxes.map((b, i) => ({ b, i, r: boxRatio(b) })).sort((a, b) => a.r - b.r);
    const pieces: ReadLine[] = new Array(boxes.length);
    for (let s = 0; s < order.length; s += 8) {
      const batch = order.slice(s, s + 8);
      const { data, width } = recogniserInput(p, batch.map((x) => x.b));
      const t = new ort.Tensor('float32', data, [batch.length, 3, REC_HEIGHT, width]);
      const r = await rec.run({ [rec.inputNames[0]]: t });
      const probs = r[rec.outputNames[0]];
      const [, steps, classes] = probs.dims as number[];
      batch.forEach((x, n) => {
        const { text, score } = ctcDecode(probs.data as Float32Array, steps, classes, this.characters, n);
        pieces[x.i] = { text: text.trim(), score, box: x.b };
      });
    }
    const minScore = options.minScore ?? 0.6;
    return readingOrder(pieces.filter((x) => x && x.text && x.score >= minScore), p.height);
  }

  async close(): Promise<void> {
    await this.det?.release().catch(() => undefined);
    await this.rec?.release().catch(() => undefined);
    this.det = this.rec = undefined;
  }
}
