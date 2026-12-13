// The camera's page: a hidden window that owns the webcam (the iPad's CameraHub) and runs the vision
// models on the GPU (MediaPipe in place of Apple Vision). The main process opens and closes the camera
// through it. While hand tracking runs, every camera frame goes through the hand model and its hands go
// back to the main process, where the original Core turns them into gestures (HandPoseProcessor). While
// live vision runs, the camera is looked at every 1.5 s (FrameAnalyzer), and any picture can be looked
// at on request (a screen capture, an attached photo): sceneAnalysis.ts.
//
// Frames are read straight from the camera's track (MediaStreamTrackProcessor), so nothing depends on
// the window being shown or painted.
import { FaceLandmarker, HandLandmarker } from '@mediapipe/tasks-vision';
import type { VisionControl, VisionReply, VisionScene } from '../../shared/ipc';
import { handPoints, type SeenHand } from '../../shared/vision';
import { appAsset } from '../support/appAsset';
import { analyzePicture, decodePicture, jpegOf } from './sceneAnalysis';

/** The hand model, downloaded with the other models (setup/manifest.json). */
const MODEL = 'kyora-app://models/mediapipe/hand_landmarker.task';

// MediaStreamTrackProcessor (Chromium) is not in TypeScript's DOM library yet.
declare const MediaStreamTrackProcessor: {
  new (init: { track: MediaStreamTrack; maxBufferSize?: number }): { readable: ReadableStream<VideoFrame> };
};

class NoModel extends Error {}

let stream: MediaStream | null = null;
let reader: ReadableStreamDefaultReader<VideoFrame> | null = null;
let side: 'front' | 'back' | null = null;
let cameraLabel = '';
let cameraId = '';
/** Bumped whenever the camera closes or changes: a running frame loop of an older one stops. */
let generation = 0;
let handsOn = false;
let landmarker: HandLandmarker | null = null;
let loading: Promise<HandLandmarker> | null = null;
let lastTimestamp = 0;
/** For the log: the first hands after the camera opened. */
let handsSeen = false;
let jpegWanted: ((dataURL: string | null) => void)[] = [];
/** Live vision: a look at the camera every 1.5 s (FrameAnalyzer.interval), and those waiting for one now. */
let sceneOn = false;
let sceneBusy = false;
let lastScene = 0;
let sceneWanted: ((scene: VisionScene | null) => void)[] = [];
const SCENE_INTERVAL = 1500;
/** The "look at me" cue (AttentionService): the nearest face, about five times a second. */
let attentionOn = false;
let lastAttention = 0;
let faceModel: FaceLandmarker | null = null;
let faceLoading: Promise<FaceLandmarker> | null = null;

const reply = (r: VisionReply) => window.kyora.vision.reply(r);

/** Windows' infrared face-sign-in camera is not a camera to look through. */
const INFRARED = /\bIR\b|infra-?red/i;
const BACK = /\b(back|rear|environment|world)\b/i;
const FRONT = /\b(front|user|integrated|internal|built-?in|facetime)\b/i;

/** The camera for a side: "front" is the laptop's own camera; "back" a world-facing or an external one. */
async function cameraFor(position: 'front' | 'back'): Promise<MediaDeviceInfo | null> {
  let devices = (await navigator.mediaDevices.enumerateDevices()).filter((d) => d.kind === 'videoinput');
  if (devices.length && devices.every((d) => !d.label)) {
    // The names come once the camera has been opened once.
    const probe = await navigator.mediaDevices.getUserMedia({ video: true, audio: false });
    probe.getTracks().forEach((t) => t.stop());
    devices = (await navigator.mediaDevices.enumerateDevices()).filter((d) => d.kind === 'videoinput');
  }
  const usable = devices.filter((d) => !INFRARED.test(d.label));
  const pool = usable.length ? usable : devices;
  if (!pool.length) return null;
  const front = pool.find((d) => FRONT.test(d.label) && !BACK.test(d.label)) ?? pool.find((d) => !BACK.test(d.label)) ?? pool[0];
  if (position === 'front') return front;
  return pool.find((d) => BACK.test(d.label)) ?? pool.find((d) => d !== front) ?? null;
}

function closeCamera() {
  generation++;
  void reader?.cancel().catch(() => undefined);
  reader = null;
  stream?.getTracks().forEach((t) => t.stop());
  stream = null;
  side = null;
  for (const w of jpegWanted) w(null);
  jpegWanted = [];
  for (const w of sceneWanted) w(null);
  sceneWanted = [];
}

async function openCamera(position: 'front' | 'back'): Promise<Omit<VisionReply, 'id'>> {
  if (stream && side === position) return { ok: true, camera: cameraLabel, deviceId: cameraId };
  let device: MediaDeviceInfo | null;
  try {
    device = await cameraFor(position);
  } catch (e) {
    return failure(e);
  }
  if (!device) return { ok: false, error: 'no-camera' };
  let next: MediaStream;
  try {
    next = await navigator.mediaDevices.getUserMedia({
      audio: false,
      video: { deviceId: device.deviceId ? { exact: device.deviceId } : undefined, width: { ideal: 1280 }, height: { ideal: 720 }, frameRate: { ideal: 30 } },
    });
  } catch (e) {
    return failure(e);
  }
  closeCamera();
  handsSeen = false;
  stream = next;
  side = position;
  cameraLabel = device.label || 'camera';
  cameraId = next.getVideoTracks()[0]?.getSettings().deviceId ?? device.deviceId;
  const track = next.getVideoTracks()[0];
  const gen = generation;
  reader = new MediaStreamTrackProcessor({ track, maxBufferSize: 1 }).readable.getReader();
  void pump(reader, gen);
  return { ok: true, camera: cameraLabel, deviceId: cameraId };
}

function failure(e: unknown): Omit<VisionReply, 'id'> {
  const name = (e as { name?: string })?.name ?? '';
  const message = (e as { message?: string })?.message ?? String(e);
  if (name === 'NotAllowedError' || name === 'SecurityError') return { ok: false, error: 'denied', message };
  if (name === 'NotFoundError' || name === 'OverconstrainedError') return { ok: false, error: 'no-camera', message };
  // NotReadableError: another app holds the camera, or Windows turned it off.
  return { ok: false, error: 'failed', message: name ? `${name}: ${message}` : message };
}

/** Every camera frame: the hands (while tracking runs) and the picture asked for. */
async function pump(r: ReadableStreamDefaultReader<VideoFrame>, gen: number) {
  let first = true;
  while (gen === generation) {
    let frame: VideoFrame | undefined;
    try {
      const next = await r.read();
      if (next.done) break;
      frame = next.value;
    } catch {
      break;
    }
    try {
      if (gen !== generation) break;
      if (first) { first = false; console.info(`camera: first frame ${frame.displayWidth}×${frame.displayHeight}`); }
      if (jpegWanted.length) await sendJPEG(frame);
      if (handsOn && landmarker) findHands(landmarker, frame);
      const now = performance.now();
      if (attentionOn && faceModel && side === 'front' && now - lastAttention >= 200) {
        lastAttention = now;
        lookAtFace(faceModel, frame);
      }
      if (!sceneBusy && (sceneWanted.length || (sceneOn && now - lastScene >= SCENE_INTERVAL))) {
        sceneBusy = true;
        lastScene = now;
        const picture = await createImageBitmap(frame);
        void lookAt(picture);
      }
    } catch (e) {
      console.error('camera frame', e);
    } finally {
      frame.close();
    }
  }
}

function findHands(model: HandLandmarker, frame: VideoFrame) {
  // The model wants a timestamp that only ever grows (milliseconds).
  const now = Math.max(performance.now(), lastTimestamp + 1);
  lastTimestamp = now;
  const result = model.detectForVideo(frame, now);
  if (result.landmarks.length && !handsSeen) { handsSeen = true; console.info(`hand model: ${result.landmarks.length} hand(s) in view`); }
  const hands: SeenHand[] = result.landmarks.map((landmarks, i) => {
    const side = result.handedness[i]?.[0];
    const chirality = side?.categoryName === 'Left' ? 'left' : side?.categoryName === 'Right' ? 'right' : null;
    return { ...handPoints(landmarks), confidence: side?.score ?? 1, chirality };
  });
  window.kyora.vision.hands({ hands, time: now / 1000 });
}

async function sendJPEG(frame: VideoFrame) {
  const waiting = jpegWanted;
  jpegWanted = [];
  let url: string | null = null;
  try {
    const canvas = new OffscreenCanvas(frame.displayWidth, frame.displayHeight);
    canvas.getContext('2d')!.drawImage(frame, 0, 0);
    const blob = await canvas.convertToBlob({ type: 'image/jpeg', quality: 0.85 });
    url = await new Promise<string>((resolve, reject) => {
      const fr = new FileReader();
      fr.onload = () => resolve(String(fr.result));
      fr.onerror = () => reject(fr.error);
      fr.readAsDataURL(blob);
    });
  } catch {
    url = null;
  }
  for (const w of waiting) w(url);
}

/** AttentionService.process: the largest face, where it turns (yaw) and tilts (pitch), and how wide it is. */
function lookAtFace(model: FaceLandmarker, frame: VideoFrame) {
  const at = Math.max(performance.now(), lastTimestamp + 1);
  lastTimestamp = at;
  const r = model.detectForVideo(frame, at);
  let best = -1, bestArea = 0, bestWidth = 0;
  r.faceLandmarks.forEach((points, i) => {
    let x0 = 1, x1 = 0, y0 = 1, y1 = 0;
    for (const p of points) { x0 = Math.min(x0, p.x); x1 = Math.max(x1, p.x); y0 = Math.min(y0, p.y); y1 = Math.max(y1, p.y); }
    const area = (x1 - x0) * (y1 - y0);
    if (area > bestArea) { bestArea = area; best = i; bestWidth = x1 - x0; }
  });
  const m = best >= 0 ? r.facialTransformationMatrixes?.[best]?.data : undefined;
  if (best < 0 || !m || m.length < 16) { window.kyora.vision.attention({ face: null }); return; }
  // The head's rotation (MediaPipe's matrices are column-major): yaw about the vertical axis, pitch
  // about the horizontal one.
  const R = (i: number, j: number) => m[j * 4 + i];
  const yaw = Math.atan2(R(0, 2), R(2, 2));
  const pitch = Math.asin(Math.max(-1, Math.min(1, -R(1, 2))));
  window.kyora.vision.attention({ face: { yaw, pitch, width: bestWidth } });
}

function faceLandmarker(): Promise<FaceLandmarker> {
  faceLoading ??= (async () => {
    const res = await fetch('kyora-app://models/mediapipe/face_landmarker.task').catch(() => null);
    if (!res || !res.ok) throw new NoModel('the face model is not downloaded');
    const bytes = new Uint8Array(await res.arrayBuffer());
    const wasm = { wasmLoaderPath: appAsset('mediapipe/vision_wasm_internal.js'), wasmBinaryPath: appAsset('mediapipe/vision_wasm_internal.wasm') };
    const options = (delegate: 'GPU' | 'CPU') => ({
      baseOptions: { modelAssetBuffer: bytes, delegate }, runningMode: 'VIDEO' as const, numFaces: 3,
      outputFacialTransformationMatrixes: true, outputFaceBlendshapes: false,
    });
    try {
      faceModel = await FaceLandmarker.createFromOptions(wasm, options('GPU'));
    } catch {
      faceModel = await FaceLandmarker.createFromOptions(wasm, options('CPU'));
    }
    console.info('camera: face model ready (look-at-me cue)');
    return faceModel;
  })();
  faceLoading.catch(() => { faceLoading = null; });
  return faceLoading;
}

/** FrameAnalyzer.analyze: one look at the camera, to whoever waits for it and (live vision) to main. */
async function lookAt(picture: ImageBitmap) {
  let scene: VisionScene | null = null;
  try {
    const [analysis, jpeg] = await Promise.all([analyzePicture(picture), jpegOf(picture)]);
    scene = { analysis, jpeg };
  } catch (e) {
    console.error('camera: a look at the scene failed', e);
  } finally {
    picture.close();
    sceneBusy = false;
  }
  const waiting = sceneWanted;
  sceneWanted = [];
  for (const w of waiting) w(scene);
  if (scene && sceneOn && stream) window.kyora.vision.scene(scene);
}

/** The hand model, on the GPU where it runs (on the processor otherwise). */
function handModel(): Promise<HandLandmarker> {
  loading ??= (async () => {
    const res = await fetch(MODEL).catch(() => null);
    if (!res || !res.ok) throw new NoModel('the hand model is not downloaded');
    const bytes = new Uint8Array(await res.arrayBuffer());
    const wasm = { wasmLoaderPath: appAsset('mediapipe/vision_wasm_internal.js'), wasmBinaryPath: appAsset('mediapipe/vision_wasm_internal.wasm') };
    const options = (delegate: 'GPU' | 'CPU') => ({
      baseOptions: { modelAssetBuffer: bytes, delegate },
      runningMode: 'VIDEO' as const,
      numHands: 2,
      minHandDetectionConfidence: 0.5,
      minHandPresenceConfidence: 0.5,
      minTrackingConfidence: 0.5,
    });
    let model: HandLandmarker;
    let where = 'GPU';
    try {
      model = await HandLandmarker.createFromOptions(wasm, options('GPU'));
    } catch (e) {
      console.warn('hand model: the GPU refused, using the processor', e);
      model = await HandLandmarker.createFromOptions(wasm, options('CPU'));
      where = 'processor';
    }
    // The first run compiles the model's GPU programs (a second or more): done now, before the camera
    // opens, so the first hands are followed at once.
    const began = performance.now();
    const blank = new OffscreenCanvas(256, 256);
    blank.getContext('2d')!.fillRect(0, 0, 256, 256);
    model.detectForVideo(blank, Math.max(performance.now(), lastTimestamp + 1));
    lastTimestamp = performance.now();
    console.info(`hand model on the ${where} (ready in ${Math.round(performance.now() - began)} ms)`);
    landmarker = model;
    return model;
  })();
  loading.catch(() => { loading = null; });
  return loading;
}

async function setHands(on: boolean): Promise<Omit<VisionReply, 'id'>> {
  if (!on) { handsOn = false; return { ok: true }; }
  try {
    await handModel();
  } catch (e) {
    handsOn = false;
    if (e instanceof NoModel) return { ok: false, error: 'no-model', message: e.message };
    return { ok: false, error: 'failed', message: (e as Error)?.message ?? String(e) };
  }
  handsOn = true;
  return { ok: true };
}

async function handle(c: VisionControl): Promise<Omit<VisionReply, 'id'>> {
  switch (c.op) {
    case 'open': {
      // The model first: a camera that opens without it would only light up for nothing.
      if (c.hands) {
        const h = await setHands(true);
        if (!h.ok) return h;
      } else {
        handsOn = false;
      }
      const opened = await openCamera(c.position);
      if (!opened.ok) handsOn = false;
      return opened;
    }
    case 'hands': return setHands(c.on);
    case 'close': closeCamera(); handsOn = false; sceneOn = false; attentionOn = false; return { ok: true };
    case 'jpeg': {
      if (!stream) return { ok: false, error: 'no-camera' };
      const jpeg = await new Promise<string | null>((resolve) => jpegWanted.push(resolve));
      return { ok: jpeg !== null, jpeg };
    }
    case 'scene':
      sceneOn = c.on;
      lastScene = 0;
      return { ok: true };
    case 'sceneNow': {
      if (!stream) return { ok: false, error: 'no-camera' };
      const scene = await new Promise<VisionScene | null>((resolve) => sceneWanted.push(resolve));
      return scene ? { ok: true, analysis: scene.analysis, jpeg: scene.jpeg } : { ok: false, error: 'failed' };
    }
    case 'analyze': {
      const picture = await decodePicture(c.bytes, c.type);
      try {
        return { ok: true, analysis: await analyzePicture(picture) };
      } finally {
        picture.close();
      }
    }
    case 'pdfText': {
      const { pdfText } = await import('./pdfReader');
      return { ok: true, pdf: await pdfText(c.bytes, c.maxPages) };
    }
    case 'pdfRender': {
      const { pdfRender } = await import('./pdfReader');
      return { ok: true, renders: await pdfRender(c.bytes, c.pages) };
    }
    case 'attention': {
      if (!c.on) { attentionOn = false; return { ok: true }; }
      try {
        await faceLandmarker();
      } catch (e) {
        return e instanceof NoModel ? { ok: false, error: 'no-model', message: e.message } : { ok: false, error: 'failed', message: String(e) };
      }
      attentionOn = true;
      return { ok: true };
    }
  }
}

/** Start answering the main process (it waits for the first reply, id 0, before it asks anything). */
export function startVisionPage() {
  window.kyora.vision.onControl((c) => {
    void handle(c).then((r) => reply({ id: c.id, ...r }), (e) => reply({ id: c.id, ok: false, error: 'failed', message: String(e) }));
  });
  reply({ id: 0, ok: true });
}
