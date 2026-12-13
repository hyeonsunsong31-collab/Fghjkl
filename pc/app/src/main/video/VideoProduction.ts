// Makes one video from a plan, entirely on the PC (Video/VideoProduction.swift): the pictures
// (animation in any of the five styles, free photographs, or illustrations), the soundtrack with the
// narration, every frame composed with its text and encoded to H.264 on the GPU's encoder, the sound
// in AAC, and a quality check that can send the frames round again with a fix.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import type { VideoPageEvent, VideoPictureMode, VideoStage, VideoStyle } from '../../shared/video';
import { videoBitrate } from '../../shared/video';
import type { CoreAPI } from '../core/CoreAPI';
import { Log } from '../support/log';
import { FrameSource } from './VideoFrames';
import { photographs, illustrations, type ImageGenerator, type MediaItem, type ShotPicture, type ShotWords } from './VideoMediaFetcher';
import { muxVideo } from './VideoMux';
import { recordNarration, type Narrate, type TimedText } from './VideoNarrator';
import { Mp4Writer } from './Mp4Writer';
import type { VideoPageHost } from './VideoPageHost';

/** The Core's plan for a video (video.prepare): the brief and plan as JSON text, and what the app reads of them. */
export interface PreparedVideo {
  brief: string;
  plan: string;
  request: string;
  korean: boolean;
  style: VideoStyle;
  source: 'procedural' | 'internet' | 'generated';
  topic: string;
  title: string;
  width: number;
  height: number;
  fps: number;
  duration: number;
  frameCount: number;
  storyboard: string[];
  shots: (ShotWords & { start: number; duration: number; weather: string; summary: string; summaryKorean: string })[];
  estimate: number;
  sampleTimes: number[];
  narration: TimedText[];
  srt: string;
}

/** A finished video and how it was made (VideoResult). */
export interface VideoResult {
  id: string;
  fileName: string;
  subtitleName: string | null;
  title: string;
  style: VideoStyle;
  seconds: number;
  width: number;
  height: number;
  fps: number;
  /** Unix seconds. */
  created: number;
  request: string;
  /** "GPU 3D", "CPU 3D", "vector 2D", "pixel art", "photographs", "illustrations". */
  renderer: string;
  report: string;
  passed: boolean;
  score: number;
  credits: string[];
  renderSeconds: number;
  /** What was asked for, so changes still work after a restart (JSON text). */
  brief: string | null;
}

export class CancelledError extends Error {
  constructor() { super('cancelled'); }
}

/** The page cannot draw on the GPU (no WebGL2): the CPU renderer takes over. */
export class GpuUnavailable extends Error {}

export interface ProductionDeps {
  core: CoreAPI;
  /** kyora-core, for the renderer processes. */
  coreExe: string;
  page: VideoPageHost;
  narrate: Narrate;
  videosDir: string;
  cacheDir: string;
  fetch(url: string): Promise<Uint8Array | null>;
  /** An NVIDIA GPU (NVENC for a VP9 → H.264 conversion). */
  nvidia: boolean;
  images: ImageGenerator | null;
}

export type Progress = (stage: VideoStage, fraction: number, preview: string | null) => void;

interface QualityReport {
  passed: boolean; score: number; summaryKorean: string; summaryEnglish: string; issues: string[]; exposureGain: number; blankOrFrozen: boolean;
}
interface Sample { time: number; width: number; height: number; rgba: Uint8Array }

/** The frames the quality check copies (VideoProduction.renderFrames' `wantSample`), each with its time. */
export function sampleFrames(times: number[], fps: number, total: number): { index: number; time: number }[] {
  const out: { index: number; time: number }[] = [];
  let next = 0;
  for (let index = 0; index < total && next < times.length; index++) {
    const t = index / fps;
    if (t + 0.5 / fps >= times[next]!) {
      out.push({ index, time: t });
      next++;
    }
  }
  return out;
}

/** The style's picture source: the flat style's operations, pixel art, the GPU's 3D, or the CPU 3D renderer. */
export function pictureMode(style: VideoStyle, photoMode: boolean, gpu = false): VideoPictureMode {
  if (photoMode) return 'photo';
  if (style === 'flat2D') return 'flat';
  if (style === 'pixel2D') return 'pixel';
  return gpu ? 'gpu' : 'soft';
}

export function rendererName(mode: VideoPictureMode, source: PreparedVideo['source']): string {
  switch (mode) {
    case 'photo': return source === 'internet' ? 'photographs' : 'illustrations';
    case 'flat': return 'vector 2D';
    case 'pixel': return 'pixel art';
    case 'soft': return 'CPU 3D';
    case 'gpu': return 'GPU 3D';
  }
}

let jobCounter = 0;

export class VideoProduction {
  private plan: string;
  private pictures = new Map<number, ShotPicture>();
  private renderer = '';
  private cancelled = false;
  private cancelHooks = new Set<() => void>();
  readonly korean: boolean;

  constructor(private readonly p: PreparedVideo, private readonly deps: ProductionDeps) {
    this.plan = p.plan;
    this.korean = p.korean;
  }

  cancel() {
    this.cancelled = true;
    for (const h of this.cancelHooks) h();
  }

  private check() { if (this.cancelled) throw new CancelledError(); }

  async run(progress: Progress): Promise<VideoResult> {
    const started = Date.now();
    const { core } = this.deps;
    const p = this.p;
    const work = fs.mkdtempSync(path.join(os.tmpdir(), 'kyora-video-'));
    try {
      // 1. Pictures for photo-based videos (or animation when there are none).
      let photoMode = false;
      if (p.source === 'internet' || p.source === 'generated') {
        progress('pictures', 0, null);
        await this.deps.page.open();
        this.deps.page.send({ kind: 'clearPictures' });
        const media = {
          core, cacheDir: this.deps.cacheDir, fetch: this.deps.fetch,
          decode: (shot: number, bytes: Uint8Array, maxPixels: number) => this.deps.page.picture(shot, bytes, maxPixels),
          drop: (shot: number) => this.deps.page.send({ kind: 'dropPicture', shot }),
        };
        const cancelled = () => this.cancelled;
        this.pictures = p.source === 'internet'
          ? await photographs(this.plan, p.shots, p.topic, media, (f) => progress('pictures', f, null), cancelled)
          : await illustrations(p.shots, this.deps.images, media, (f) => progress('pictures', f, null), cancelled);
        // At least half the shots need a picture, or the animation is the better video.
        photoMode = this.pictures.size * 2 >= p.shots.length && this.pictures.size > 0;
        if (photoMode) {
          const items: MediaItem[] = [];
          for (let i = 0; i < p.shots.length; i++) { const item = this.pictures.get(i)?.item; if (item) items.push(item); }
          this.plan = (await core.call<{ plan: string }>('video.credits', { plan: this.plan, items, korean: this.korean })).plan;
        }
      }
      this.check();

      // 2. The soundtrack: music, effects, ambience, and the narration recorded on the PC.
      progress('sound', 0, null);
      const lines = await recordNarration(p.narration, this.korean, this.deps.narrate, () => this.cancelled);
      this.check();
      progress('sound', 0.4, null);
      const wav = path.join(work, 'sound.wav');
      const sound = await core.call<{ stats: any; hasSound: boolean; frames: number; lines: number }>('video.soundtrack', {
        plan: this.plan, wav, lines: lines.map((l) => ({ start: l.start, sampleRate: l.sampleRate, samples: l.samples })),
      });
      progress('sound', 1, null);
      this.check();

      // 3. Frames, encoded as they are made; then the quality check, once more with a fix.
      const base = (await core.call<{ value: string }>('video.fileName', { title: p.title, time: started / 1000 })).value;
      const fileName = `${base}.mp4`;
      const out = path.join(this.deps.videosDir, fileName);
      let attempt = 0;
      let report: QualityReport | null = null;
      let thumbnail: Uint8Array | null = null;
      let exposureBias = 1;
      let forceCPU = false;
      for (;;) {
        let outcome: { samples: Sample[]; thumbnail: Uint8Array | null };
        try {
          outcome = await this.renderFrames(out, work, sound.hasSound ? wav : null, photoMode, exposureBias, forceCPU, progress);
        } catch (e) {
          // No WebGL on this PC after all: the CPU renderer draws the 3D styles, as on an iPad without Metal.
          if (!(e instanceof GpuUnavailable)) throw e;
          Log.tools.warn(`Video: ${e.message}; the CPU renderer draws the 3D`);
          forceCPU = true;
          continue;
        }
        thumbnail = outcome.thumbnail;
        progress('checking', 0.5, null);
        report = await core.call<QualityReport>('video.quality', { plan: this.plan, samples: outcome.samples, audio: sound.hasSound ? sound.stats : null });
        Log.tools.info(`Video: attempt ${attempt + 1} renderer=${this.renderer} ${report.summaryEnglish}`);
        if (report.passed || attempt >= 1) break;
        attempt++;
        // One more pass with what the check suggests. The CPU renderers draw the same frames again
        // whatever the pass (only the GPU renderer takes an exposure or gives way to the CPU), so
        // their second pass would change nothing.
        if (this.renderer !== 'GPU 3D') break;
        if (report.blankOrFrozen) forceCPU = true;
        else if (Math.abs(report.exposureGain - 1) > 0.05) exposureBias = report.exposureGain;
        else break;
      }
      progress('finishing', 1, null);

      let subtitleName: string | null = null;
      if (p.srt) {
        subtitleName = `${base}.srt`;
        try { fs.writeFileSync(path.join(this.deps.videosDir, subtitleName), p.srt, 'utf8'); } catch { subtitleName = null; }
      }
      const credits: string[] = [];
      for (let i = 0; i < p.shots.length; i++) { const c = this.pictures.get(i)?.credit; if (c) credits.push(c); }
      const result: VideoResult = {
        id: crypto.randomUUID(), fileName, subtitleName, title: p.title, style: p.style, seconds: p.duration, width: p.width, height: p.height, fps: p.fps,
        created: started / 1000, request: p.request, renderer: this.renderer, report: this.korean ? report!.summaryKorean : report!.summaryEnglish,
        passed: report!.passed, score: report!.score, credits, renderSeconds: (Date.now() - started) / 1000, brief: p.brief,
      };
      if (thumbnail) { try { fs.writeFileSync(path.join(this.deps.videosDir, `${base}.jpg`), thumbnail); } catch { /* none */ } }
      await core.call('video.note.write', { path: path.join(this.deps.videosDir, `${base}.json`), note: result }).catch((e) => Log.tools.warn(`Video note: ${(e as Error).message}`));
      return result;
    } finally {
      fs.rmSync(work, { recursive: true, force: true });
    }
  }

  private async renderFrames(out: string, work: string, audio: string | null, photoMode: boolean, exposureBias: number, forceCPU: boolean,
                             progress: Progress): Promise<{ samples: Sample[]; thumbnail: Uint8Array | null }> {
    const p = this.p;
    const { page } = this.deps;
    await page.open();
    const mode = pictureMode(p.style, photoMode, !forceCPU && page.webgl2 !== false);
    this.renderer = rendererName(mode, p.source);
    const pictures = [...this.pictures.entries()].map(([shot, pic]) => ({ shot, width: pic.width, height: pic.height }));
    const source = await FrameSource.open(this.deps.coreExe, this.plan, mode, pictures, (l) => Log.tools.warn(`[video core] ${l}`));
    const total = source.total;
    const sampled = sampleFrames(p.sampleTimes, p.fps, total);
    const timeOf = new Map(sampled.map((s) => [s.index, s.time]));
    const thumbnail = sampled.find((s) => s.time >= p.duration * 0.3)?.index ?? -1;
    const job = ++jobCounter;
    const bitrate = videoBitrate(p.width, p.height, p.fps);
    const samples: Sample[] = [];
    let thumb: Uint8Array | null = null;
    let preview: string | null = null;
    let consumed = -1;
    let writer: Mp4Writer | null = null;
    let codec = '';
    let failure: string | null = null;
    let finished: { frames: number; encodeSeconds: number } | null = null;
    let wake: (() => void) | null = null;
    const nudge = () => { const w = wake; wake = null; w?.(); };
    const videoFile = path.join(work, 'picture.mp4');
    let started: Extract<VideoPageEvent, { kind: 'started' }> | null = null;
    const stopListening = page.listen((e) => {
      if (!('job' in e) || e.job !== job) return;
      switch (e.kind) {
        case 'started': started = e; break;
        case 'chunk': try { writer?.add(e); } catch (err) { failure = (err as Error).message; } break;
        case 'sample': samples.push({ time: timeOf.get(e.index) ?? e.index / p.fps, width: e.width, height: e.height, rgba: e.rgba }); break;
        case 'thumbnail': thumb = e.jpeg; break;
        case 'preview': preview = e.dataURL; break;
        case 'consumed': consumed = Math.max(consumed, e.index); break;
        case 'finished': finished = { frames: e.frames, encodeSeconds: e.encodeSeconds }; break;
        case 'failed': failure = e.message; break;
      }
      nudge();
    });
    const pageGone = (reason: string) => { failure = reason; nudge(); };
    page.onGone = pageGone;
    const cancelHook = () => nudge();
    this.cancelHooks.add(cancelHook);
    const waitFor = async (ready: () => boolean, timeoutMs: number, what: string) => {
      const until = Date.now() + timeoutMs;
      while (!ready()) {
        if (this.cancelled) throw new CancelledError();
        if (failure) throw new Error(failure);
        if (Date.now() > until) throw new Error(what);
        await new Promise<void>((resolve) => { wake = resolve; setTimeout(resolve, 500); });
      }
      if (failure) throw new Error(failure);
    };
    try {
      await page.open();
      page.send({ kind: 'start', job: {
        job, width: p.width, height: p.height, fps: p.fps, total, mode, pictureWidth: source.pictureWidth, pictureHeight: source.pictureHeight, bitrate,
        samples: sampled.map((s) => s.index), thumbnail, exposureBias, style: p.style,
      } });
      await waitFor(() => !!started, 30_000, 'the video page did not start');
      const s = started as unknown as Extract<VideoPageEvent, { kind: 'started' }>;
      if (!s.ok && s.error?.startsWith('webgl')) throw new GpuUnavailable(s.error);
      if (!s.ok) throw new Error(`the video encoder could not be set up (${s.error ?? s.codec})`);
      if (s.gpu) Log.tools.info(`Video: GPU 3D on ${s.gpu}`);
      codec = s.codec;
      writer = new Mp4Writer(videoFile, codec.startsWith('vp09') ? 'vp9' : 'avc', p.width, p.height, p.fps);
      Log.tools.info(`Video: ${total} frames ${p.width}x${p.height}@${p.fps} [${this.renderer}] codec=${codec} (${s.hardware}) workers=${source.workerCount}`);
      let lastProgress = 0;
      let lastPreview: string | null = null;
      const t0 = Date.now();
      for await (const f of source.frames()) {
        this.check();
        // At most a few frames ahead of the page: the frames are big, and the page takes them in order.
        await waitFor(() => f.index - consumed <= 6, 180_000, 'the video page stopped taking frames');
        page.send({ kind: 'frame', frame: { job, index: f.index, fade: f.fade, fadeWhite: f.fadeWhite, overlays: f.overlays, picture: f.picture, crop: f.crop, gpu: f.gpu } });
        const now = Date.now();
        const fresh = preview !== lastPreview ? preview : null;
        if (fresh || now - lastProgress > 250 || f.index + 1 === total) {
          lastProgress = now;
          lastPreview = preview;
          progress('frames', (f.index + 1) / total, fresh);
        }
        if ((f.index + 1) % 15 === 0 || f.index + 1 === total) {
          Log.tools.info(`Video: frame ${f.index + 1}/${total} ${((Date.now() - t0) / 1000 / (f.index + 1)).toFixed(2)} s/frame [${this.renderer}]`);
        }
      }
      page.send({ kind: 'finish', job });
      await waitFor(() => !!finished, 300_000, 'the video encoder did not finish');
      writer.finish();
      progress('finishing', 0.3, null);
      const done = finished as unknown as Extract<VideoPageEvent, { kind: 'finished' }>;
      const gpuPart = done.gpuSeconds !== undefined ? ` gpu ${done.gpuSeconds.toFixed(2)} s at ${Math.round((done.gpuScale ?? 1) * 100)}%` : '';
      Log.tools.info(`Video: encoded ${writer.pieces} pieces, ${(writer.bytes / 1e6).toFixed(1)} MB, encode ${done.encodeSeconds.toFixed(1)} s${gpuPart}`);
      await muxVideo({ video: videoFile, audio, out, transcode: !codec.startsWith('avc'), bitrate, nvidia: this.deps.nvidia, seconds: p.duration });
      samples.sort((a, b) => a.time - b.time);
      return { samples, thumbnail: thumb };
    } catch (e) {
      page.send({ kind: 'cancel', job });
      writer?.cancel();
      fs.rmSync(out, { force: true });
      throw e;
    } finally {
      stopListening();
      if (page.onGone === pageGone) page.onGone = undefined;
      this.cancelHooks.delete(cancelHook);
      await source.close();
    }
  }
}
