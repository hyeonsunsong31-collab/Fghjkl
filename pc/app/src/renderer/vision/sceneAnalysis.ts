// A look at one picture (VisionEngine.run on the iPad, with MediaPipe's models on the GPU in place of
// Apple Vision's requests): the objects in it (EfficientDet, COCO's 80 kinds — people and animals
// among them), what the picture shows (EfficientNet, ImageNet's 1,000), faces, hands (for the raised
// fingers), QR codes and barcodes (ZXing), and the colours (24 × 24 samples, as VisionEngine.palette).
// A model that is not downloaded yet, or that this PC cannot run, is left out; the rest still look.
import { FaceDetector, HandLandmarker, ImageClassifier, ObjectDetector } from '@mediapipe/tasks-vision';
import { prepareZXingModule, readBarcodes } from 'zxing-wasm/reader';
import zxingWasm from 'zxing-wasm/reader/zxing_reader.wasm?url';
import { handPoints, type FrameAnalysis } from '../../shared/vision';
import { appAsset } from '../support/appAsset';

const MODELS = 'kyora-app://models/mediapipe/';
const WASM = () => ({ wasmLoaderPath: appAsset('mediapipe/vision_wasm_internal.js'), wasmBinaryPath: appAsset('mediapipe/vision_wasm_internal.wasm') });

export type Picture = ImageBitmap | VideoFrame | OffscreenCanvas;
const sizeOf = (p: Picture) => ('displayWidth' in p ? { width: p.displayWidth, height: p.displayHeight } : { width: p.width, height: p.height });

interface Models { objects: ObjectDetector | null; classes: ImageClassifier | null; faces: FaceDetector | null; hands: HandLandmarker | null }
let models: Promise<Models> | null = null;
let zxingReady: Promise<unknown> | null = null;

async function modelBytes(file: string): Promise<Uint8Array | null> {
  const res = await fetch(MODELS + file).catch(() => null);
  return res && res.ok ? new Uint8Array(await res.arrayBuffer()) : null;
}

/** One model, on the GPU where it runs (else the processor); null when it is not downloaded. */
async function make<T>(file: string, create: (bytes: Uint8Array, delegate: 'GPU' | 'CPU') => Promise<T>): Promise<T | null> {
  const bytes = await modelBytes(file);
  if (!bytes) return null;
  try {
    return await create(bytes, 'GPU');
  } catch {
    try { return await create(bytes, 'CPU'); } catch (e) { console.error(`vision model ${file} failed`, e); return null; }
  }
}

function loadModels(): Promise<Models> {
  models ??= (async () => {
    // One after another: each sets up its own graph in MediaPipe's runtime.
    const base = (bytes: Uint8Array, delegate: 'GPU' | 'CPU') => ({ modelAssetBuffer: bytes, delegate });
    const objects = await make('efficientdet_lite2.tflite', (b, d) => ObjectDetector.createFromOptions(WASM(), { baseOptions: base(b, d), runningMode: 'IMAGE', maxResults: 25, scoreThreshold: 0.3 }));
    const classes = await make('efficientnet_lite2.tflite', (b, d) => ImageClassifier.createFromOptions(WASM(), { baseOptions: base(b, d), runningMode: 'IMAGE', maxResults: 12, scoreThreshold: 0.05 }));
    const faces = await make('blaze_face_short_range.tflite', (b, d) => FaceDetector.createFromOptions(WASM(), { baseOptions: base(b, d), runningMode: 'IMAGE', minDetectionConfidence: 0.5 }));
    const hands = await make('hand_landmarker.task', (b, d) => HandLandmarker.createFromOptions(WASM(), { baseOptions: base(b, d), runningMode: 'IMAGE', numHands: 2 }));
    console.info(`camera: scene models ready (${[objects && 'objects', classes && 'scenes', faces && 'faces', hands && 'hands'].filter(Boolean).join(', ') || 'none downloaded yet'})`);
    return { objects, classes, faces, hands };
  })();
  return models;
}

/** The picture drawn at most `maxSide` pixels on its longest side. */
function drawn(p: Picture, maxSide: number): OffscreenCanvas {
  const { width, height } = sizeOf(p);
  const k = Math.min(1, maxSide / Math.max(width, height));
  const canvas = new OffscreenCanvas(Math.max(1, Math.round(width * k)), Math.max(1, Math.round(height * k)));
  const g = canvas.getContext('2d')!;
  g.drawImage(p as CanvasImageSource, 0, 0, canvas.width, canvas.height);
  return canvas;
}

/** VisionEngine.palette: the picture in 24 × 24 (drawn small), r g b from 0 to 1. */
function colourSamples(p: Picture): number[] {
  const c = new OffscreenCanvas(24, 24);
  const g = c.getContext('2d', { willReadFrequently: true })!;
  g.imageSmoothingQuality = 'low';
  g.drawImage(p as CanvasImageSource, 0, 0, 24, 24);
  const d = g.getImageData(0, 0, 24, 24).data;
  const out: number[] = [];
  for (let i = 0; i < d.length; i += 4) out.push(d[i] / 255, d[i + 1] / 255, d[i + 2] / 255);
  return out;
}

/** QR codes and barcodes (ZXing, from the app's own files). */
async function codes(p: Picture): Promise<string[]> {
  zxingReady ??= Promise.resolve(prepareZXingModule({
    overrides: { locateFile: (path: string, prefix: string) => (path.endsWith('.wasm') ? appAsset(zxingWasm) : prefix + path) },
    fireImmediately: true,
  }));
  await zxingReady;
  const canvas = drawn(p, 1600);
  const image = canvas.getContext('2d', { willReadFrequently: true })!.getImageData(0, 0, canvas.width, canvas.height);
  const found = await readBarcodes(image, { tryHarder: true, maxNumberOfSymbols: 4 });
  const out: string[] = [];
  for (const r of found) if (r.isValid && r.text && !out.includes(r.text)) out.push(r.text);
  return out;
}

/** Everything the models see in the picture. */
export async function analyzePicture(p: Picture): Promise<FrameAnalysis> {
  const m = await loadModels();
  const { width, height } = sizeOf(p);
  const source = p as ImageBitmap;
  const safely = <T>(what: string, f: () => T, fallback: T): T => { try { return f(); } catch (e) { console.error(`vision ${what} failed`, e); return fallback; } };
  const objects = m.objects ? safely('objects', () => m.objects!.detect(source).detections.map((d) => ({ name: d.categories[0]?.categoryName ?? '', score: d.categories[0]?.score ?? 0 })).filter((o) => o.name), []) : [];
  const classes = m.classes ? safely('scene', () => (m.classes!.classify(source).classifications[0]?.categories ?? []).map((c) => ({ name: c.categoryName, score: c.score })), []) : [];
  const faces = m.faces ? safely('faces', () => m.faces!.detect(source).detections.length, 0) : 0;
  const hands = m.hands ? safely('hands', () => m.hands!.detect(source).landmarks.map((l) => handPoints(l)), []) : [];
  const barcodes = await codes(p).catch((e) => { console.error('vision codes failed', e); return [] as string[]; });
  return { width, height, objects, classes, faces, hands, barcodes, rgb: colourSamples(p) };
}

/** The picture as a JPEG data URL, at most `maxSide` pixels (for the language model and the log). */
export async function jpegOf(p: Picture, maxSide = 1280): Promise<string | null> {
  try {
    const blob = await drawn(p, maxSide).convertToBlob({ type: 'image/jpeg', quality: 0.85 });
    return await new Promise<string>((resolve, reject) => {
      const fr = new FileReader();
      fr.onload = () => resolve(String(fr.result));
      fr.onerror = () => reject(fr.error);
      fr.readAsDataURL(blob);
    });
  } catch {
    return null;
  }
}

/** A picture's encoded bytes (PNG, JPEG…) as a bitmap, at most 2048 pixels on its longest side (as
 *  VisionEngine.fitted: a full screen or a 12-megapixel photo reads as well at that size). */
export async function decodePicture(bytes: Uint8Array, type: string): Promise<ImageBitmap> {
  const bitmap = await createImageBitmap(new Blob([bytes as BlobPart], { type }));
  const longest = Math.max(bitmap.width, bitmap.height);
  if (longest <= 2048) return bitmap;
  const k = 2048 / longest;
  const fitted = await createImageBitmap(bitmap, { resizeWidth: Math.round(bitmap.width * k), resizeHeight: Math.round(bitmap.height * k), resizeQuality: 'high' });
  bitmap.close();
  return fitted;
}
