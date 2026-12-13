// The video studio's shared shapes: the panel's state and actions (main ⇄ HUD) and the render page's
// protocol (main ⇄ the hidden video page that draws, encodes and samples every frame).

/** VideoBrief.Style */
export type VideoStyle = 'flat2D' | 'pixel2D' | 'hd2D' | 'toon3D' | 'realistic';
/** VideoBrief.Source */
export type VideoSource = 'procedural' | 'internet' | 'generated';
/** VideoProduction.Stage */
export type VideoStage = 'pictures' | 'sound' | 'frames' | 'finishing' | 'checking';
/** VideoStudio.Phase */
export type VideoPhase = 'idle' | 'working' | 'done' | 'failed' | 'cancelled';

export const VIDEO_STYLES: VideoStyle[] = ['flat2D', 'pixel2D', 'hd2D', 'toon3D', 'realistic'];

/** VideoBrief.Style.englishName / koreanName */
export const VIDEO_STYLE_NAMES: Record<VideoStyle, { en: string; ko: string }> = {
  flat2D: { en: '2D cartoon', ko: '2D 카툰' },
  pixel2D: { en: '2D pixel art', ko: '2D 픽셀 아트' },
  hd2D: { en: 'HD-2D', ko: 'HD-2D' },
  toon3D: { en: '3D animation', ko: '3D 애니메이션' },
  realistic: { en: 'realistic', ko: '실사풍' },
};

export function styleName(style: VideoStyle, korean: boolean): string {
  const n = VIDEO_STYLE_NAMES[style] ?? VIDEO_STYLE_NAMES.toon3D;
  return korean ? n.ko : n.en;
}

/** A finished video as the panel shows it (VideoResult). */
export interface VideoResultView {
  id: string;
  fileName: string;
  title: string;
  style: VideoStyle;
  seconds: number;
  width: number;
  height: number;
  fps: number;
  /** Unix seconds. */
  created: number;
  renderer: string;
  report: string;
  passed: boolean;
  score: number;
  credits: string[];
  renderSeconds: number;
  /** kyora-app://videos/… addresses the panel's player and tiles load. */
  url: string;
  thumbnail: string;
}

/** The video studio panel's state (VideoStudio's observable properties). */
export interface VideoView {
  phase: VideoPhase;
  stage: VideoStage;
  progress: number;
  /** The latest frame (JPEG data URL) while a video is made, or the current video's thumbnail. */
  preview: string | null;
  /** The preview is pixel art (shown crisp). */
  pixelPreview: boolean;
  /** The look of the brief changes apply to (the chips light it). */
  style: VideoStyle | null;
  hasVideo: boolean;
  working: boolean;
  storyboard: string[];
  current: VideoResultView | null;
  history: VideoResultView[];
  message: string;
  korean: boolean;
  /** Seconds the job was expected to take, and when it started (ms). */
  estimate: number;
  startedAt: number | null;
  /** Kyora's sentence for the time it takes (TimeEstimator.phrase). */
  estimatePhrase: string;
  /** A line under the buttons (saved, revealed…). */
  note: string;
  /** Whether making videos works on this PC (FFmpeg and the core are there). */
  available: boolean;
}

export type VideoAction =
  | { kind: 'state' }
  | { kind: 'request'; text: string; style: VideoStyle | null; source: VideoSource }
  | { kind: 'restyle'; style: VideoStyle }
  | { kind: 'cancel' }
  | { kind: 'select'; id: string }
  | { kind: 'delete'; id: string }
  | { kind: 'save'; id: string }
  | { kind: 'reveal'; id: string };

// The render page -------------------------------------------------------------------------------------

/** How a frame's picture arrives: the flat style's operations, a small picture to enlarge, or a photograph's crop. */
export type VideoPictureMode = 'flat' | 'pixel' | 'soft' | 'photo';

export interface VideoTextBox {
  x: number; y: number; width: number; height: number; fontSize: number;
  bold: boolean; alignment: number; backdrop: boolean; outline: boolean; shadow: boolean; maxLines: number;
}

export interface VideoOverlay {
  kind: 'title' | 'caption' | 'subtitle' | 'credit';
  opacity: number;
  lines: string[];
  box: VideoTextBox;
}

export interface VideoCrop { shot: number; x: number; y: number; width: number; height: number }

/** One frame for the page to compose and encode. */
export interface VideoFrameMessage {
  job: number;
  index: number;
  fade: number;
  fadeWhite: boolean;
  overlays: VideoOverlay[];
  /** Flat: 32-bit words (API_Video.flatWords); pixel / soft: RGBA of pictureWidth × pictureHeight. */
  picture?: Uint8Array;
  crop?: VideoCrop;
}

/** A job for the page: one pass over every frame of a video. */
export interface VideoJob {
  job: number;
  width: number;
  height: number;
  fps: number;
  total: number;
  mode: VideoPictureMode;
  pictureWidth: number;
  pictureHeight: number;
  bitrate: number;
  /** Frames copied for the quality check (320 px wide), and the one the thumbnail is made from. */
  samples: number[];
  thumbnail: number;
}

/** What the page says back. */
export type VideoPageEvent =
  | { kind: 'ready' }
  | { kind: 'started'; job: number; codec: string; hardware: string; ok: boolean; error?: string }
  | { kind: 'consumed'; job: number; index: number }
  | { kind: 'chunk'; job: number; data: Uint8Array; key: boolean; timestamp: number; duration: number; decoderConfig?: { codec: string; description?: Uint8Array; codedWidth?: number; codedHeight?: number } }
  | { kind: 'sample'; job: number; index: number; width: number; height: number; rgba: Uint8Array }
  | { kind: 'thumbnail'; job: number; jpeg: Uint8Array }
  | { kind: 'preview'; job: number; dataURL: string }
  | { kind: 'finished'; job: number; frames: number; encodeSeconds: number }
  | { kind: 'failed'; job: number; message: string }
  | { kind: 'picture'; id: number; ok: boolean; width: number; height: number };

/** What main sends the page. */
export type VideoPageCommand =
  | { kind: 'start'; job: VideoJob }
  | { kind: 'frame'; frame: VideoFrameMessage }
  | { kind: 'finish'; job: number }
  | { kind: 'cancel'; job: number }
  /** A downloaded picture to decode (at most `maxPixels` on its long side), kept as shot `shot`. */
  | { kind: 'picture'; id: number; shot: number; bytes: Uint8Array; maxPixels: number }
  | { kind: 'dropPicture'; shot: number }
  | { kind: 'clearPictures' };

/** H.264 level for a frame size and rate (macroblocks per frame and per second). */
export function avcLevel(width: number, height: number, fps: number): number {
  const mbs = Math.ceil(width / 16) * Math.ceil(height / 16);
  const rate = mbs * fps;
  const levels: [number, number, number][] = [
    [31, 3600, 108_000], [32, 5120, 216_000], [40, 8192, 245_760], [42, 8704, 522_240],
    [50, 22_080, 589_824], [51, 36_864, 983_040], [52, 36_864, 2_073_600],
  ];
  for (const [level, maxFrame, maxRate] of levels) if (mbs <= maxFrame && rate <= maxRate) return level;
  return 52;
}

/** The codec strings to try, best first: H.264 High, Main, Baseline at the level the size needs. */
export function avcCodecs(width: number, height: number, fps: number): string[] {
  const level = avcLevel(width, height, fps).toString(16).padStart(2, '0').toUpperCase();
  return [`avc1.6400${level}`, `avc1.4D00${level}`, `avc1.4200${level}`];
}

/** VideoEncoder's rate: about 0.12 bits a pixel (3.3 Mbit/s for 720p at 30 frames a second). */
export function videoBitrate(width: number, height: number, fps: number): number {
  return Math.max(Math.floor(width * height * fps * 0.12), 800_000);
}

// The flat style's drawing operations ------------------------------------------------------------------

export type FlatPaint =
  | { type: 'solid'; color: [number, number, number, number] }
  | { type: 'linear'; a: [number, number, number, number]; b: [number, number, number, number]; x0: number; y0: number; x1: number; y1: number }
  | { type: 'radial'; a: [number, number, number, number]; b: [number, number, number, number]; cx: number; cy: number; r: number };

export interface FlatOp {
  fill: boolean;
  closed: boolean;
  width: number;
  paint: FlatPaint;
  /** Each contour's points as x, y pairs. */
  contours: Float32Array[];
}

/** API_Video.flatWords read back (little-endian 32-bit words; floats in place). */
export function decodeFlatOps(bytes: Uint8Array): FlatOp[] {
  const aligned = bytes.byteOffset % 4 === 0 ? bytes : bytes.slice();
  const words = new Uint32Array(aligned.buffer, aligned.byteOffset, aligned.byteLength >> 2);
  const floats = new Float32Array(aligned.buffer, aligned.byteOffset, aligned.byteLength >> 2);
  const ops: FlatOp[] = [];
  let i = 0;
  const color = (): [number, number, number, number] => { const c: [number, number, number, number] = [floats[i]!, floats[i + 1]!, floats[i + 2]!, floats[i + 3]!]; i += 4; return c; };
  const count = words[i++] ?? 0;
  for (let k = 0; k < count && i < words.length; k++) {
    const head = words[i++]!;
    const fill = (head & 0xff) === 0;
    const paintType = (head >> 8) & 0xff;
    const closed = ((head >> 16) & 0xff) === 1;
    const width = floats[i++]!;
    let paint: FlatPaint;
    if (paintType === 1) {
      const a = color(); const b = color();
      paint = { type: 'linear', a, b, x0: floats[i]!, y0: floats[i + 1]!, x1: floats[i + 2]!, y1: floats[i + 3]! };
      i += 4;
    } else if (paintType === 2) {
      const a = color(); const b = color();
      paint = { type: 'radial', a, b, cx: floats[i]!, cy: floats[i + 1]!, r: floats[i + 2]! };
      i += 3;
    } else {
      paint = { type: 'solid', color: color() };
    }
    const contourCount = words[i++]!;
    const contours: Float32Array[] = [];
    for (let c = 0; c < contourCount; c++) {
      const n = words[i++]!;
      contours.push(floats.slice(i, i + n * 2));
      i += n * 2;
    }
    ops.push({ fill, closed, width, paint, contours });
  }
  return ops;
}
