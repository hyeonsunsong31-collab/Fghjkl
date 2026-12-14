// Pictures drawn on the PC (the iPad's Image Playground): SD-Turbo in a utility process
// (imageWorker.ts), on the graphics card through DirectML (the faster adapter of a laptop's two), on
// the processor otherwise. The model opens for a batch of pictures and closes after it, so its
// graphics memory goes back to the language model; while it draws, the language model can step aside
// when the card has too little memory for both.
import { nativeImage, utilityProcess, type UtilityProcess } from 'electron';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { modelsDir } from '../paths';
import { Log } from '../support/log';
import type { ImageModels, ImageProvider } from './imageRunner';
import type { ImageReply, ImageRequest } from './imageWorker';

type Ask = ImageRequest extends infer R ? (R extends { id: number } ? Omit<R, 'id'> : never) : never;

/** Where the download puts SD-Turbo (setup/manifest.json, the "image" row). */
export function imageModels(root = modelsDir): ImageModels | null {
  const dir = path.join(root, 'sd-turbo');
  const m: ImageModels = {
    textEncoder: path.join(dir, 'text_encoder.onnx'), unet: path.join(dir, 'unet.onnx'),
    vaeDecoder: path.join(dir, 'vae_decoder.onnx'), tokenizer: path.join(dir, 'tokenizer.json'),
  };
  return Object.values(m).every((f) => fs.existsSync(f)) ? m : null;
}

/** RGBA → a JPEG (Electron's encoder wants BGRA). */
export function jpegOf(rgba: Uint8Array, width: number, height: number): Uint8Array {
  const bgra = Buffer.alloc(rgba.length);
  for (let i = 0; i < rgba.length; i += 4) {
    bgra[i] = rgba[i + 2]!;
    bgra[i + 1] = rgba[i + 1]!;
    bgra[i + 2] = rgba[i]!;
    bgra[i + 3] = rgba[i + 3]!;
  }
  return new Uint8Array(nativeImage.createFromBitmap(bgra, { width, height }).toJPEG(92));
}

export interface ImageProcessOptions {
  /** Whether to try the graphics card. */
  gpu: () => boolean;
  /** Free graphics memory now, in MiB (null: unknown). */
  freeVRAM?: () => Promise<number | null>;
  /** The language model steps aside (its memory freed); the function brings it back. */
  yieldGPU?: () => Promise<() => Promise<void>>;
}

export class ImageProcess {
  private child?: UtilityProcess;
  private nextId = 1;
  private pending = new Map<number, { resolve: (r: ImageReply) => void; reject: (e: Error) => void; timer: NodeJS.Timeout }>();
  private opening?: Promise<ImageProvider | null>;
  private restore: (() => Promise<void>) | null = null;
  provider: ImageProvider | null = null;
  /** Pictures drawn since the model opened, and how long each took. */
  drawn = 0;
  lastMs = 0;
  /** Where the last batch was drawn ('GPU' or 'CPU'). */
  lastDevice: string | null = null;

  constructor(private readonly script: string, private readonly o: ImageProcessOptions) {}

  get available(): boolean { return imageModels() !== null; }

  private start(): UtilityProcess {
    if (this.child) return this.child;
    const child = utilityProcess.fork(this.script, [], { serviceName: 'Kyora picture maker', stdio: 'pipe' });
    child.stdout?.on('data', (d) => Log.tools.info(`[image] ${String(d).trim()}`));
    child.stderr?.on('data', (d) => { const t = String(d).trim(); if (!/W:onnxruntime/.test(t)) Log.tools.warn(`[image] ${t}`); });
    child.on('message', (reply: ImageReply) => {
      const p = this.pending.get(reply.id);
      if (!p) return;
      this.pending.delete(reply.id);
      clearTimeout(p.timer);
      p.resolve(reply);
    });
    child.on('exit', (code) => {
      if (this.child === child) { this.child = undefined; this.opening = undefined; this.provider = null; }
      for (const [id, p] of this.pending) {
        clearTimeout(p.timer);
        p.reject(new Error(`the picture maker ended (code ${code})`));
        this.pending.delete(id);
      }
    });
    this.child = child;
    return child;
  }

  private ask(message: Ask, timeoutMs: number): Promise<ImageReply> {
    const child = this.start();
    const id = this.nextId++;
    return new Promise<ImageReply>((resolve, reject) => {
      const timer = setTimeout(() => {
        this.pending.delete(id);
        reject(new Error(`the picture maker did not answer in ${Math.round(timeoutMs / 1000)} s`));
        child.kill();
      }, timeoutMs);
      this.pending.set(id, { resolve, reject, timer });
      child.postMessage({ ...message, id });
    }).then((reply) => {
      if (reply.error) throw new Error(reply.error);
      return reply;
    });
  }

  /** Open the model (once per batch); null when it is not downloaded. */
  private open(): Promise<ImageProvider | null> {
    this.opening ??= (async () => {
      const models = imageModels();
      if (!models) return null;
      const began = Date.now();
      const wanted: ImageProvider = process.platform === 'win32' && this.o.gpu() ? 'dml' : 'cpu';
      if (wanted === 'dml' && this.o.yieldGPU && this.o.freeVRAM) {
        // SD-Turbo needs about 3 GB of the card; with less free, the language model steps aside meanwhile.
        const free = await this.o.freeVRAM().catch(() => null);
        if (free !== null && free < 3300) {
          Log.tools.info(`Pictures: ${free} MiB of graphics memory free; the language model steps aside while they are drawn`);
          this.restore = await this.o.yieldGPU();
        }
      }
      const threads = Math.max(1, os.cpus().length - 2);
      const r = await this.ask({ op: 'open', models, provider: wanted, threads }, 300_000);
      this.provider = r.provider ?? 'cpu';
      this.lastDevice = this.provider === 'dml' ? 'GPU' : 'CPU';
      this.drawn = 0;
      Log.tools.info(`Pictures: SD-Turbo ready on ${this.provider === 'dml' ? `the GPU (DirectML adapter ${r.deviceId})` : 'the CPU'} in ${((Date.now() - began) / 1000).toFixed(1)} s`);
      return this.provider;
    })();
    this.opening.catch(() => { this.opening = undefined; void this.finish(); });
    return this.opening;
  }

  /** One picture (512×512, JPEG) of the words, or null when the model is not there. Two steps: crisper
   *  than one at a fraction of a second more on the graphics card. */
  async generate(prompt: string, seed: number, steps = 2): Promise<Uint8Array | null> {
    if (!(await this.open())) return null;
    const r = await this.ask({ op: 'generate', prompt, seed, steps }, this.provider === 'dml' ? 120_000 : 600_000);
    const image = r.image!;
    this.drawn++;
    this.lastMs = image.ms;
    return jpegOf(image.rgba, image.width, image.height);
  }

  /** The batch is done: the model closes (its memory freed) and the language model comes back — in the
   *  background, while the video goes on to its sound and frames. */
  async finish() {
    const child = this.child;
    this.child = undefined;
    this.opening = undefined;
    this.provider = null;
    child?.kill();
    const restore = this.restore;
    this.restore = null;
    if (restore) void restore().catch((e) => Log.tools.warn(`Pictures: the language model did not come back: ${(e as Error).message}`));
  }
}
