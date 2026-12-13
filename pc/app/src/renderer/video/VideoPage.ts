// The video studio's hidden page (VideoCompositor + VideoEncoder.swift): every frame is composed on a
// canvas (compose.ts), copied for the quality check, the thumbnail and the panel's preview when asked,
// and encoded to H.264 by WebCodecs — on the RTX laptop through Media Foundation's NVENC encoder, else
// in software. The encoded pieces go to main, which writes the MP4 and adds the sound with FFmpeg.
// Main sends the frames in order and waits for each to be taken, so nothing piles up here.
import '@fontsource/nunito/800.css';
import { avcCodecs, type VideoFrameMessage, type VideoJob, type VideoPageCommand, type VideoPageEvent } from '../../shared/video';
import { drawCrop, drawFade, drawFill, drawFlatWords, drawOverlays, drawParticles, drawSky, overlayFont } from './compose';
import { FinishPass } from './finish';
import { Gpu3D } from './Gpu3D';

interface Running {
  job: VideoJob;
  canvas: HTMLCanvasElement;
  ctx: CanvasRenderingContext2D;
  /** The small pictures of the pixel and CPU-3D styles, before they are enlarged. */
  picture: HTMLCanvasElement;
  pictureCtx: CanvasRenderingContext2D;
  encoder: VideoEncoder;
  samples: Set<number>;
  queue: VideoFrameMessage[];
  busy: boolean;
  failed: boolean;
  started: number;
  encodeSeconds: number;
  frames: number;
  lastPreview: number;
  finishing: boolean;
  fonts: Set<string>;
  /** The 3D styles on the GPU: three.js, the sky's small picture, the camera finish. */
  gpu: Gpu3D | null;
  sky: HTMLCanvasElement | null;
  finish: FinishPass | null;
}

const send = (e: VideoPageEvent) => window.kyora.videoPage.send(e);

/** A copy of an encoder's description (an ArrayBuffer or a view into one). */
function bytesOf(source: AllowSharedBufferSource): Uint8Array {
  if (ArrayBuffer.isView(source)) return new Uint8Array(source.buffer, source.byteOffset, source.byteLength).slice();
  return new Uint8Array(source as ArrayBuffer).slice();
}
let running: Running | null = null;
/** Downloaded pictures for the photo videos, by shot. */
const pictures = new Map<number, ImageBitmap>();

async function supportedConfig(job: VideoJob): Promise<{ config: VideoEncoderConfig; hardware: string } | null> {
  const base = { width: job.width, height: job.height, bitrate: job.bitrate, framerate: job.fps, bitrateMode: 'variable' as const, latencyMode: 'quality' as const };
  for (const codec of avcCodecs(job.width, job.height, job.fps)) {
    for (const hardwareAcceleration of ['prefer-hardware', 'no-preference'] as const) {
      const config: VideoEncoderConfig = { ...base, codec, hardwareAcceleration, avc: { format: 'avc' } };
      try {
        const s = await VideoEncoder.isConfigSupported(config);
        if (s.supported) return { config: s.config ?? config, hardware: hardwareAcceleration };
      } catch { /* the next one */ }
    }
  }
  // VP9 as a last resort (main converts it to H.264 with FFmpeg).
  const vp9: VideoEncoderConfig = { ...base, codec: 'vp09.00.40.08' };
  try {
    if ((await VideoEncoder.isConfigSupported(vp9)).supported) return { config: vp9, hardware: 'no-preference' };
  } catch { /* none */ }
  return null;
}

async function start(job: VideoJob) {
  stop();
  const found = await supportedConfig(job);
  if (!found) {
    send({ kind: 'started', job: job.job, codec: '', hardware: '', ok: false, error: 'no H.264 encoder' });
    return;
  }
  const canvas = document.createElement('canvas');
  canvas.width = job.width;
  canvas.height = job.height;
  const ctx = canvas.getContext('2d', { alpha: false })!;
  const picture = document.createElement('canvas');
  picture.width = Math.max(1, job.pictureWidth);
  picture.height = Math.max(1, job.pictureHeight);
  const pictureCtx = picture.getContext('2d')!;
  let gpu: Gpu3D | null = null;
  let finish: FinishPass | null = null;
  if (job.mode === 'gpu') {
    try {
      gpu = new Gpu3D(job.width, job.height, job.style ?? 'toon3D', (line) => console.log(line));
      gpu.exposureBias = job.exposureBias ?? 1;
      finish = new FinishPass();
    } catch (e) {
      gpu?.dispose();
      send({ kind: 'started', job: job.job, codec: '', hardware: '', ok: false, error: `webgl: ${(e as Error).message}` });
      return;
    }
  }
  const r: Running = {
    job, canvas, ctx, picture, pictureCtx,
    encoder: null as unknown as VideoEncoder,
    samples: new Set(job.samples), queue: [], busy: false, failed: false,
    started: performance.now(), encodeSeconds: 0, frames: 0, lastPreview: 0, finishing: false, fonts: new Set(),
    gpu, sky: gpu ? document.createElement('canvas') : null, finish,
  };
  r.encoder = new VideoEncoder({
    output: (chunk, meta) => {
      if (running !== r) return;
      const data = new Uint8Array(chunk.byteLength);
      chunk.copyTo(data);
      const config = meta?.decoderConfig;
      send({
        kind: 'chunk', job: job.job, data, key: chunk.type === 'key', timestamp: chunk.timestamp, duration: chunk.duration ?? Math.round(1e6 / job.fps),
        decoderConfig: config ? {
          codec: config.codec,
          description: config.description ? bytesOf(config.description) : undefined,
          codedWidth: config.codedWidth, codedHeight: config.codedHeight,
        } : undefined,
      });
    },
    error: (e) => fail(r, `the encoder stopped: ${e.message}`),
  });
  try {
    r.encoder.configure(found.config);
  } catch (e) {
    send({ kind: 'started', job: job.job, codec: found.config.codec, hardware: found.hardware, ok: false, error: (e as Error).message });
    return;
  }
  running = r;
  send({ kind: 'started', job: job.job, codec: found.config.codec, hardware: found.hardware, ok: true, gpu: gpu ? gpuName() : undefined });
}

function stop() {
  const r = running;
  running = null;
  if (r && r.encoder.state !== 'closed') { try { r.encoder.close(); } catch { /* closed */ } }
  r?.gpu?.dispose();
}

/** The graphics card WebGL draws with (for the log). */
function gpuName(): string {
  try {
    const gl = document.createElement('canvas').getContext('webgl2');
    const info = gl?.getExtension('WEBGL_debug_renderer_info');
    return String(info && gl ? gl.getParameter(info.UNMASKED_RENDERER_WEBGL) : gl?.getParameter(gl.RENDERER) ?? 'unknown');
  } catch { return 'unknown'; }
}

function fail(r: Running, message: string) {
  if (r.failed) return;
  r.failed = true;
  send({ kind: 'failed', job: r.job.job, message });
  if (running === r) stop();
}

/** Canvas text needs its font loaded first (Pretendard comes in pieces by the letters used). */
async function loadFonts(r: Running, frame: VideoFrameMessage) {
  for (const o of frame.overlays) {
    const font = overlayFont(o.kind, o.box.bold, o.box.fontSize);
    const text = o.lines.join(' ');
    const key = `${font}|${text}`;
    if (r.fonts.has(key)) continue;
    r.fonts.add(key);
    try { await document.fonts.load(font, text || 'A'); } catch { /* the fallback font */ }
  }
}

async function compose(r: Running, f: VideoFrameMessage) {
  const { ctx, job } = r;
  const W = job.width;
  const H = job.height;
  await loadFonts(r, f);
  ctx.fillStyle = '#000';
  ctx.fillRect(0, 0, W, H);
  if (job.mode === 'photo') {
    const picture = f.crop ? pictures.get(f.crop.shot) : undefined;
    if (picture && f.crop) drawCrop(ctx, picture, f.crop, W);
    drawFade(ctx, f.fade, f.fadeWhite, W, H);
  } else if (job.mode === 'flat') {
    // The vector style draws its own fade.
    if (f.picture) drawFlatWords(ctx, f.picture);
  } else if (job.mode === 'gpu') {
    if (f.gpu && r.gpu && r.sky && r.finish) {
      const scene = r.gpu.render(f.gpu);
      drawSky(ctx, f.gpu.sky, r.gpu.skyExposure, W, H, r.sky);
      drawFill(ctx, scene, W, H, false);
      const [saturation, contrast, bloom, vignette, tiltShift] = f.gpu.look as [number, number, number, number, number];
      ctx.drawImage(r.finish.apply(r.canvas, W, H, { saturation, contrast, bloom, vignette, tiltShift }, f.gpu.focusY), 0, 0);
      drawParticles(ctx, f.gpu.particles);
    }
    drawFade(ctx, f.fade, f.fadeWhite, W, H);
  } else if (f.picture) {
    const pw = r.picture.width;
    const ph = r.picture.height;
    if (f.picture.byteLength === pw * ph * 4) {
      const pixels = new Uint8ClampedArray(f.picture.buffer as ArrayBuffer, f.picture.byteOffset, f.picture.byteLength);
      r.pictureCtx.putImageData(new ImageData(pixels, pw, ph), 0, 0);
      drawFill(ctx, r.picture, W, H, job.mode === 'pixel');
    }
  }
  drawOverlays(ctx, f.overlays);
}

async function copies(r: Running, index: number) {
  const { job, canvas } = r;
  if (r.samples.has(index)) {
    const w = 320;
    const h = Math.max(1, Math.round((job.height * w) / Math.max(job.width, 1)));
    const small = document.createElement('canvas');
    small.width = w;
    small.height = h;
    const g = small.getContext('2d', { willReadFrequently: true })!;
    g.imageSmoothingQuality = 'medium';
    g.drawImage(canvas, 0, 0, w, h);
    const rgba = new Uint8Array(g.getImageData(0, 0, w, h).data.buffer);
    send({ kind: 'sample', job: job.job, index, width: w, height: h, rgba });
  }
  if (index === job.thumbnail) {
    const blob = await new Promise<Blob | null>((resolve) => canvas.toBlob(resolve, 'image/jpeg', 0.8));
    if (blob) send({ kind: 'thumbnail', job: job.job, jpeg: new Uint8Array(await blob.arrayBuffer()) });
  }
  // A preview for the panel every two seconds (it redraws the panel each time).
  const now = performance.now();
  if (now - r.lastPreview > 2000) {
    r.lastPreview = now;
    const w = Math.min(640, job.width);
    const h = Math.max(1, Math.round((job.height * w) / Math.max(job.width, 1)));
    const small = document.createElement('canvas');
    small.width = w;
    small.height = h;
    const g = small.getContext('2d')!;
    g.imageSmoothingEnabled = job.mode !== 'pixel';
    g.drawImage(canvas, 0, 0, w, h);
    send({ kind: 'preview', job: job.job, dataURL: small.toDataURL('image/jpeg', 0.75) });
  }
}

async function pump(r: Running) {
  if (r.busy) return;
  r.busy = true;
  try {
    while (running === r && r.queue.length) {
      const f = r.queue.shift()!;
      await compose(r, f);
      await copies(r, f.index);
      // Hold the frame back while the encoder is behind (its own queue stays short).
      while (running === r && r.encoder.encodeQueueSize > 3) {
        await new Promise<void>((resolve) => { r.encoder.addEventListener('dequeue', () => resolve(), { once: true }); setTimeout(resolve, 200); });
      }
      if (running !== r) return;
      const t0 = performance.now();
      const frame = new VideoFrame(r.canvas, { timestamp: Math.round((f.index * 1e6) / r.job.fps), duration: Math.round(1e6 / r.job.fps) });
      r.encoder.encode(frame, { keyFrame: f.index % (r.job.fps * 2) === 0 });
      frame.close();
      r.encodeSeconds += (performance.now() - t0) / 1000;
      r.frames++;
      send({ kind: 'consumed', job: r.job.job, index: f.index });
    }
    if (running === r && r.finishing && !r.queue.length) await finish(r);
  } catch (e) {
    fail(r, (e as Error).message);
  } finally {
    r.busy = false;
  }
}

async function finish(r: Running) {
  const t0 = performance.now();
  await r.encoder.flush();
  r.encodeSeconds += (performance.now() - t0) / 1000;
  if (running !== r) return;
  send({ kind: 'finished', job: r.job.job, frames: r.frames, encodeSeconds: r.encodeSeconds, gpuSeconds: r.gpu?.averageSeconds, gpuScale: r.gpu?.scale });
  stop();
}

async function decodePicture(id: number, shot: number, bytes: Uint8Array, maxPixels: number) {
  try {
    const blob = new Blob([bytes as Uint8Array<ArrayBuffer>]);
    let bitmap = await createImageBitmap(blob);
    const long = Math.max(bitmap.width, bitmap.height);
    if (long > maxPixels) {
      // VideoMediaFetcher.downloadImage: shrunk to at most `maxPixels` on its long side.
      const f = maxPixels / long;
      const resized = await createImageBitmap(blob, { resizeWidth: Math.max(1, Math.round(bitmap.width * f)), resizeHeight: Math.max(1, Math.round(bitmap.height * f)), resizeQuality: 'high' });
      bitmap.close();
      bitmap = resized;
    }
    pictures.get(shot)?.close();
    pictures.set(shot, bitmap);
    send({ kind: 'picture', id, ok: true, width: bitmap.width, height: bitmap.height });
  } catch {
    send({ kind: 'picture', id, ok: false, width: 0, height: 0 });
  }
}

export function startVideoPage() {
  window.kyora.videoPage.onCommand((c: VideoPageCommand) => {
    switch (c.kind) {
      case 'start': void start(c.job); break;
      case 'frame': {
        const r = running;
        if (!r || r.job.job !== c.frame.job) return;
        r.queue.push(c.frame);
        void pump(r);
        break;
      }
      case 'finish': {
        const r = running;
        if (!r || r.job.job !== c.job) return;
        r.finishing = true;
        void pump(r);
        break;
      }
      case 'cancel': if (running?.job.job === c.job) stop(); break;
      case 'picture': void decodePicture(c.id, c.shot, c.bytes, c.maxPixels); break;
      case 'dropPicture': pictures.get(c.shot)?.close(); pictures.delete(c.shot); break;
      case 'clearPictures': for (const p of pictures.values()) p.close(); pictures.clear(); break;
    }
  });
  send({ kind: 'ready', webgl2: Gpu3D.available() });
}
