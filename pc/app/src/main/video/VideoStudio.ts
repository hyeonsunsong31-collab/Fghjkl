// The video studio (Video/VideoStudio.swift): turns a spoken or typed request into a finished video,
// keeps the last one ready for changes ("make it longer", "3D로 바꿔줘"), shows progress and a live
// preview, and keeps every video made in Documents\Kyora\Videos (the iPad's Files › Kyora › Videos).
// The plan, every 2D and CPU-3D frame, the soundtrack and the quality check come from the original
// Core; the PC draws, encodes (WebCodecs H.264 on the GPU's encoder) and muxes (FFmpeg).
import fs from 'node:fs';
import path from 'node:path';
import type { VideoPhase, VideoResultView, VideoSource, VideoStage, VideoStyle, VideoView } from '../../shared/video';
import { styleName } from '../../shared/video';
import type { GrammarResult } from '../../shared/types';
import type { CoreAPI } from '../core/CoreAPI';
import { Log } from '../support/log';
import { CancelledError, VideoProduction, type PreparedVideo, type ProductionDeps, type VideoResult } from './VideoProduction';

export type { VideoResult } from './VideoProduction';

export interface VideoStudioDeps extends Omit<ProductionDeps, 'core'> {
  core: CoreAPI;
  /** FFmpeg is there (it comes with the first-boot downloads). */
  ffmpegReady(): boolean;
  /** Whether the 3D styles render on the GPU (the time estimate). */
  gpu3D(): boolean;
  /** The picture height when a request names none: 1080 on a PC with an NVIDIA GPU (the iPad's 720 otherwise). */
  defaultHeight(): number;
  /** The picture model's download (the manifest's "image" row), or null where there is no manifest. */
  imageModel?: {
    missingBytes(): number;
    fetch(onProgress: (p: { received: number; total: number; state: string; error?: string }) => void): Promise<boolean>;
    /** Where pictures were last drawn ('GPU' / 'CPU'). */
    device(): string | null;
  } | null;
}

export class VideoStudio {
  /** The video studio is part of this build (each video still needs FFmpeg, see `available`). */
  readonly installed: boolean = true;
  phase: VideoPhase = 'idle';
  stage: VideoStage = 'pictures';
  /** 0…1 over the whole job. */
  progress = 0;
  preview: string | null = null;
  /** The brief changes apply to (JSON text from the core) and its plan. */
  brief: string | null = null;
  plan: PreparedVideo | null = null;
  storyboard: string[] = [];
  current: VideoResult | null = null;
  history: VideoResult[] = [];
  message = '';
  korean = false;
  estimate = 0;
  estimatePhrase = '';
  startedAt: number | null = null;
  /** A line under the panel's buttons (saved, revealed…). */
  note = '';
  /** The picture model's download in progress. */
  private imageDownload: { received: number; total: number; error: string | null } | null = null;
  private imageError: string | null = null;
  /** Finished (result) or failed (null): the sentence for the conversation. */
  onFinished?: (made: VideoResult | null, sentence: string) => void;
  /** The panel redraws. */
  onChange?: () => void;
  private production: VideoProduction | null = null;
  private photoSource = false;
  /** Each job's number: a replaced job's late messages are ignored. */
  private jobID = 0;
  /** When a video was last started, finished or chosen. */
  private lastActivity: number | null = null;
  private loaded = false;

  constructor(private readonly deps: VideoStudioDeps | null = null) {}

  get isWorking(): boolean { return this.phase === 'working'; }
  /** A video exists (or is being made) that changes can apply to. */
  get hasVideo(): boolean { return this.brief !== null; }
  get available(): boolean { return !!this.deps && this.deps.ffmpegReady(); }

  private changed() { this.onChange?.(); }

  /**
   * Whether a sentence without the word "video" may change the last video: while one is being made,
   * with the studio open, or within half an hour of the last one.
   */
  acceptsEdits(panelOpen: boolean): boolean {
    if (!this.brief) return false;
    if (panelOpen || this.isWorking) return true;
    if (this.lastActivity === null) return false;
    return Date.now() - this.lastActivity < 30 * 60_000;
  }

  /** "Make it longer", "밤으로", "3D로" for the current video (Core VideoRouting.isVideoEdit). */
  async isVideoEdit(text: string, _parsed: GrammarResult, spaceOpen: boolean): Promise<boolean> {
    if (!this.deps) return false;
    return (await this.deps.core.call<{ value: boolean }>('video.isVideoEdit', { text, hasVideo: this.hasVideo, spaceOpen })).value;
  }

  /** Whether a typed request is a change to the last video (VideoBrief.isEdit). */
  async isEdit(text: string): Promise<boolean> {
    if (!this.deps) return false;
    return (await this.deps.core.call<{ value: boolean }>('video.isEdit', { text })).value;
  }

  // Requests ------------------------------------------------------------------------------------------

  /** A new video from a request; returns what Kyora says straight away. */
  async make(request: string, korean: boolean, style: VideoStyle | null = null, source: VideoSource | null = null): Promise<string> {
    return this.start({ mode: 'make', request, korean, style: style ?? undefined, source: source ?? undefined }, false, korean);
  }

  /** The last video changed as asked (a new one when there is none). */
  async refine(request: string, korean: boolean): Promise<string> {
    if (!this.brief) return this.make(request, korean);
    return this.start({ mode: 'refine', request, korean, brief: this.brief }, true, korean);
  }

  /** The same video in another style. */
  async restyle(style: VideoStyle): Promise<string | null> {
    if (!this.brief) return null;
    return this.start({ mode: 'restyle', brief: this.brief, style, korean: this.korean }, true, this.korean);
  }

  cancel() { this.production?.cancel(); }

  private async start(params: Record<string, unknown>, refining: boolean, korean: boolean): Promise<string> {
    const deps = this.deps;
    if (!deps) return VideoStudio.unavailableText(korean);
    if (!deps.ffmpegReady()) return VideoStudio.unavailableText(korean);
    this.production?.cancel();
    const p = await deps.core.call<PreparedVideo>('video.prepare', { ...params, gpu3D: deps.gpu3D(), defaultHeight: deps.defaultHeight() });
    this.brief = p.brief;
    this.plan = p;
    this.korean = p.korean;
    this.storyboard = p.storyboard;
    this.phase = 'working';
    this.stage = 'pictures';
    this.progress = 0;
    this.preview = null;
    this.message = '';
    this.note = '';
    this.photoSource = p.source !== 'procedural';
    this.lastActivity = Date.now();
    this.estimate = p.estimate;
    this.estimatePhrase = (await deps.core.call<{ value: string }>('time.phrase', { seconds: p.estimate, language: p.korean ? 'ko' : 'en' })).value;
    this.startedAt = Date.now();
    const production = new VideoProduction(p, deps);
    this.production = production;
    const job = ++this.jobID;
    Log.tools.info(`Video: start style=${p.style} ${p.width}x${p.height} ${p.frameCount} frames source=${p.source}`);
    this.changed();
    void production.run((stage, fraction, image) => this.progressed(job, stage, fraction, image))
      .then((result) => this.ended(job, result, null, false))
      .catch((e) => this.ended(job, null, e instanceof CancelledError ? null : (e as Error).message || String(e), e instanceof CancelledError));
    return this.announcement(p, refining);
  }

  // Progress ------------------------------------------------------------------------------------------

  private progressed(job: number, s: VideoStage, fraction: number, image: string | null) {
    if (job !== this.jobID || this.phase !== 'working') return;
    this.stage = s;
    const pictures = this.photoSource ? 0.12 : 0;
    const sound = 0.08;
    const frames = 1 - pictures - sound - 0.04;
    switch (s) {
      case 'pictures': this.progress = pictures * fraction; break;
      case 'sound': this.progress = pictures + sound * fraction; break;
      case 'frames': this.progress = pictures + sound + frames * fraction; break;
      case 'finishing': case 'checking': this.progress = Math.max(this.progress, 0.96 + 0.04 * fraction); break;
    }
    if (image) this.preview = image;
    this.changed();
  }

  private ended(job: number, result: VideoResult | null, error: string | null, cancelled: boolean) {
    if (job !== this.jobID) return;
    this.production = null;
    this.deps?.page.idle();
    if (result) this.finished(result);
    else if (cancelled) this.stopped();
    else this.failed(error ?? 'unknown');
  }

  private finished(result: VideoResult) {
    this.phase = 'done';
    this.progress = 1;
    this.lastActivity = Date.now();
    this.current = result;
    this.history = [result, ...this.history.filter((r) => r.fileName !== result.fileName)];
    this.preview = this.thumbnailURL(result);
    this.message = result.report;
    const ko = this.korean;
    const seconds = result.seconds.toFixed(0);
    const style = styleName(result.style, ko);
    const took = result.renderSeconds.toFixed(0);
    const sentence = ko
      ? `영상 「${result.title}」을(를) 완성했습니다. ${seconds}초, ${result.width}×${result.height}, ${style}입니다 (제작 ${took}초). ${result.report}`
      : `Your video “${result.title}” is ready, sir: ${seconds} seconds, ${result.width}×${result.height}, ${style}, made in ${took} s. ${result.report}`;
    Log.tools.info(`Video: done ${result.fileName} renderer=${result.renderer} score=${result.score} passed=${result.passed} ${took}s`);
    this.changed();
    this.onFinished?.(result, sentence);
  }

  private failed(reason: string) {
    this.phase = 'failed';
    this.message = reason;
    Log.tools.error(`Video: failed: ${reason}`);
    const sentence = this.korean ? `죄송합니다. 영상을 만들지 못했습니다: ${reason}` : `I'm afraid the video could not be made, sir: ${reason}`;
    this.changed();
    this.onFinished?.(null, sentence);
  }

  private stopped() {
    if (this.phase !== 'working') return;
    this.phase = 'cancelled';
    this.message = this.korean ? '영상 제작을 멈췄습니다.' : 'Stopped.';
    this.changed();
  }

  // What Kyora says -------------------------------------------------------------------------------------

  private announcement(p: PreparedVideo, refining: boolean): string {
    const ko = p.korean;
    const seconds = p.duration.toFixed(0);
    const style = styleName(p.style, ko);
    const time = this.estimatePhrase;
    let source = '';
    if (p.source === 'internet') source = ko ? ' 무료 공개 사진을 찾아 쓰고, 출처는 끝에 표시하겠습니다.' : " I'll use free public photographs and credit them at the end.";
    else if (p.source === 'generated') {
      // The iPad's Image Playground made the pictures; without the picture model here the video is animated, and Kyora says where to get it.
      source = this.deps?.images?.available
        ? (ko ? ' 그림은 기기에서 직접 생성하겠습니다.' : ' The pictures will be generated on the device.')
        : (ko ? ' 이 PC에는 아직 그림 생성 모델이 없어 애니메이션으로 만들겠습니다. 영상 스튜디오의 "생성 그림"에서 그림 모델을 받으면 다음부터 그림을 직접 그립니다.'
          : " There's no picture model on this PC yet, so I'll animate it instead. Choose \"Generated art\" in the video studio to download it, and the next ones will be drawn.");
    }
    if (refining) {
      return ko ? `말씀하신 대로 바꿔서 ${style} 영상 ${seconds}초 분량으로 다시 만들겠습니다.${source} ${time}`
        : `Very good, sir. I'm remaking it as a ${seconds}-second ${style} video.${source} ${time}`;
    }
    return ko ? `알겠습니다. 「${p.title}」, ${style} 영상 ${seconds}초 분량으로 만들겠습니다.${source} ${time}`
      : `Certainly, sir. “${p.title}”: a ${seconds}-second ${style} video.${source} ${time}`;
  }

  /** Why a video cannot be made yet (FFmpeg still downloading, or no core). */
  static unavailableText(korean: boolean): string {
    return korean ? '영상을 만드는 데 필요한 FFmpeg를 아직 내려받지 못했습니다. 첫 부팅 다운로드가 끝나면 바로 만들 수 있습니다.'
      : "FFmpeg, which the videos need, hasn't finished downloading yet, sir. Videos can be made as soon as the first-boot downloads are done.";
  }

  // Library ---------------------------------------------------------------------------------------------

  /** Every video made (the notes beside them), newest first; after a restart, changes still mean the last one. */
  async loadHistory() {
    if (!this.deps || this.loaded) return;
    this.loaded = true;
    const notes = await this.deps.core.call<VideoResult[]>('video.notes.read', { folder: this.deps.videosDir }).catch(() => []);
    const found = notes.filter((r) => fs.existsSync(path.join(this.deps!.videosDir, r.fileName)));
    this.history = found.sort((a, b) => b.created - a.created);
    if (!this.current) this.current = this.history[0] ?? null;
    // "Make it longer" after a restart still means the last video.
    const last = this.history[0];
    if (!this.brief && last?.brief) {
      this.brief = last.brief;
      this.korean = /"korean":true/.test(last.brief);
    }
    if (!this.preview && this.current) this.preview = this.thumbnailURL(this.current);
    this.changed();
  }

  delete(id: string) {
    const r = this.history.find((h) => h.id === id);
    if (!r || !this.deps) return;
    const base = r.fileName.replace(/\.mp4$/i, '');
    for (const name of [r.fileName, `${base}.jpg`, `${base}.json`, ...(r.subtitleName ? [r.subtitleName] : [])]) {
      fs.rmSync(path.join(this.deps.videosDir, name), { force: true });
    }
    this.history = this.history.filter((h) => h.id !== id);
    if (this.current?.id === id) this.current = this.history[0] ?? null;
    this.preview = this.current ? this.thumbnailURL(this.current) : null;
    this.changed();
  }

  async select(id: string) {
    const r = this.history.find((h) => h.id === id);
    if (!r) return;
    this.current = r;
    this.lastActivity = Date.now();
    // Changes now apply to the video chosen.
    if (!this.isWorking && r.brief && this.deps) {
      this.brief = r.brief;
      const p = await this.deps.core.call<PreparedVideo>('video.prepare', { mode: 'plan', brief: r.brief }).catch(() => null);
      if (p) {
        this.korean = p.korean;
        this.storyboard = p.storyboard;
        this.plan = p;
      }
    }
    this.preview = this.thumbnailURL(r);
    this.changed();
  }

  /** The video's file on disk. */
  file(r: VideoResult): string { return path.join(this.deps?.videosDir ?? '', r.fileName); }

  private thumbnailURL(r: VideoResult): string | null {
    const base = r.fileName.replace(/\.mp4$/i, '');
    if (!this.deps || !fs.existsSync(path.join(this.deps.videosDir, `${base}.jpg`))) return null;
    return `kyora-app://videos/${encodeURIComponent(`${base}.jpg`)}`;
  }

  viewOf(r: VideoResult): VideoResultView {
    return {
      id: r.id, fileName: r.fileName, title: r.title, style: r.style, seconds: r.seconds, width: r.width, height: r.height, fps: r.fps,
      created: r.created, renderer: r.renderer, report: r.report, passed: r.passed, score: r.score, credits: r.credits, renderSeconds: r.renderSeconds,
      url: `kyora-app://videos/${encodeURIComponent(r.fileName)}`, thumbnail: this.thumbnailURL(r) ?? '',
    };
  }

  /** Fetch the picture model (SD-Turbo) for generated art: the panel's button. */
  async downloadImages(): Promise<void> {
    const model = this.deps?.imageModel;
    if (!model || this.imageDownload) return;
    this.imageError = null;
    this.imageDownload = { received: 0, total: model.missingBytes(), error: null };
    this.changed();
    const ok = await model.fetch((p) => {
      this.imageDownload = { received: p.received, total: p.total, error: p.error ?? null };
      this.changed();
    }).catch((e) => { this.imageError = (e as Error).message; return false; });
    if (!ok) this.imageError ??= this.imageDownload?.error ?? (this.korean ? '내려받지 못했습니다' : 'the download failed');
    this.imageDownload = null;
    Log.tools.info(`Video: picture model ${ok ? 'installed' : `not installed (${this.imageError})`}`);
    this.changed();
  }

  /** The panel's state. */
  view(): VideoView {
    return {
      phase: this.phase, stage: this.stage, progress: this.progress, preview: this.preview,
      pixelPreview: this.plan?.style === 'pixel2D', style: (this.plan?.style ?? null) as VideoStyle | null,
      hasVideo: this.hasVideo, working: this.isWorking, storyboard: this.storyboard,
      current: this.current ? this.viewOf(this.current) : null, history: this.history.map((r) => this.viewOf(r)),
      message: this.message, korean: this.korean, estimate: this.estimate, startedAt: this.startedAt, estimatePhrase: this.estimatePhrase,
      note: this.note, available: this.available,
      images: {
        installed: !!this.deps?.images?.available, downloading: !!this.imageDownload,
        received: this.imageDownload?.received ?? 0, total: this.imageDownload?.total ?? this.deps?.imageModel?.missingBytes() ?? 0,
        error: this.imageError, device: this.deps?.imageModel?.device() ?? null,
      },
    };
  }
}
