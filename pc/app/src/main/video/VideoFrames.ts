// The frames of the 2D cartoon, pixel-art and CPU-3D styles (and the photo videos' crops), made by the
// original Core's renderers in a few kyora-core processes at once: the Ryzen's cores each draw a
// stretch of the video, and the frames come back in order for the page to compose and encode.
import os from 'node:os';
import { KyoraCore } from '../core/KyoraCore';
import type { GpuFrame, VideoCrop, VideoOverlay, VideoPictureMode } from '../../shared/video';

export interface CoreFrame {
  index: number;
  time: number;
  shot: number;
  local: number;
  fade: number;
  fadeWhite: boolean;
  overlays: VideoOverlay[];
  picture?: Uint8Array;
  crop?: VideoCrop;
  gpu?: GpuFrame;
}

/** How many renderer processes: the physical cores less two (for the app and the encoder), at most six. */
export function workerCount(mode: VideoPictureMode, logical = os.cpus().length || 2): number {
  // Photo crops are cheap; the GPU's sets go to one page in order (and the core keeps what it sent).
  if (mode === 'photo' || mode === 'gpu') return 1;
  const physical = Math.max(1, Math.floor(logical / 2));
  return Math.max(1, Math.min(physical - 2, 6));
}

/** Frames per request: small for the slow CPU 3D, larger where a frame is cheap. */
export function batchSize(mode: VideoPictureMode): number {
  return mode === 'soft' ? 2 : mode === 'photo' ? 24 : mode === 'gpu' ? 4 : 6;
}

/** A frame with copies of its pieces of binary: each goes to the page on its own, not with the whole answer. */
export function detach<T>(value: T): T {
  if (value instanceof Uint8Array) return new Uint8Array(value) as T;
  if (Array.isArray(value)) return value.map((v) => detach(v)) as T;
  if (value && typeof value === 'object') {
    const out: Record<string, unknown> = {};
    for (const [k, v] of Object.entries(value)) out[k] = detach(v);
    return out as T;
  }
  return value;
}

interface Worker { core: KyoraCore; h: string; chain: Promise<unknown> }

export class FrameSource {
  private batches = new Map<number, Promise<CoreFrame[]>>();
  private closed = false;
  readonly batch: number;
  readonly batchCount: number;

  private constructor(private readonly workers: Worker[], readonly total: number, readonly mode: VideoPictureMode,
                      readonly pictureWidth: number, readonly pictureHeight: number) {
    this.batch = batchSize(mode);
    this.batchCount = Math.ceil(total / this.batch);
  }

  /** Starts the renderer processes and gives each the plan. */
  static async open(exe: string, plan: string, mode: VideoPictureMode, pictures: { shot: number; width: number; height: number }[],
                    log: (line: string) => void, count = workerCount(mode)): Promise<FrameSource> {
    const workers: Worker[] = [];
    try {
      const started = await Promise.all(Array.from({ length: count }, async () => {
        const core = new KyoraCore(exe, { restart: false, log });
        await core.start();
        return core;
      }));
      let info: { pictureWidth: number; pictureHeight: number; frameCount: number } | null = null;
      for (const core of started) {
        const r = await core.call<{ h: string; pictureWidth: number; pictureHeight: number; frameCount: number }>('video.session.open', { plan, mode, pictures });
        info = r;
        workers.push({ core, h: r.h, chain: Promise.resolve() });
      }
      return new FrameSource(workers, info!.frameCount, mode, info!.pictureWidth, info!.pictureHeight);
    } catch (e) {
      for (const w of workers) void w.core.stop(500);
      throw e;
    }
  }

  get workerCount(): number { return this.workers.length; }

  private schedule(k: number) {
    if (this.closed || k >= this.batchCount || this.batches.has(k)) return;
    const w = this.workers[k % this.workers.length]!;
    const from = k * this.batch;
    const count = Math.min(this.batch, this.total - from);
    const p = w.chain.then(() => w.core.call<{ frames: CoreFrame[] }>('video.session.frames', { h: w.h, from, count }))
      .then((r) => r.frames.map((f) => detach(f)));
    w.chain = p.catch(() => undefined);
    this.batches.set(k, p);
  }

  /** Every frame from `start`, in order. */
  async *frames(start = 0): AsyncGenerator<CoreFrame> {
    const lookahead = this.workers.length * 2;
    for (let k = Math.floor(start / this.batch); k < this.batchCount && !this.closed; k++) {
      for (let j = k; j < k + lookahead; j++) this.schedule(j);
      const frames = await this.batches.get(k)!;
      this.batches.delete(k);
      for (const f of frames) if (f.index >= start) yield f;
    }
  }

  async close() {
    this.closed = true;
    this.batches.clear();
    await Promise.all(this.workers.map((w) => w.core.stop(1000).catch(() => undefined)));
  }
}
