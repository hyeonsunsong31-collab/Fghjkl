// Reading text through the OCR utility process (ocrWorker.ts). The models open on first use — on the
// graphics card (DirectML) on a Windows PC with one, where a read of a full screen takes a fraction of
// what the processor needs — and the process is started again if it ever ends.
import { utilityProcess, type UtilityProcess } from 'electron';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { modelsDir } from '../paths';
import { Log } from '../support/log';
import type { Picture, ReadLine } from './ocr';
import type { OcrModels, OcrProvider, ReadOptions } from './ocrRunner';
import type { OcrReply, OcrRequest } from './ocrWorker';

type Ask = OcrRequest extends infer R ? (R extends { id: number } ? Omit<R, 'id'> : never) : never;

/** Where the first-boot download puts the text models (setup/manifest.json). */
export function ocrModels(root = modelsDir): OcrModels | null {
  const dir = path.join(root, 'ocr');
  const server = path.join(dir, 'PP-OCRv5_server_det.onnx'), mobile = path.join(dir, 'PP-OCRv5_mobile_det.onnx');
  const recogniser = path.join(dir, 'korean_PP-OCRv5_mobile_rec.onnx'), characters = path.join(dir, 'korean_PP-OCRv5_mobile_rec.yml');
  // The larger detector (finer text) when it was downloaded (PCs with an NVIDIA card).
  const detector = fs.existsSync(server) ? server : mobile;
  return [detector, recogniser, characters].every((f) => fs.existsSync(f)) ? { detector, recogniser, characters } : null;
}

export class OcrProcess {
  private child?: UtilityProcess;
  private nextId = 1;
  private pending = new Map<number, { resolve: (r: OcrReply) => void; reject: (e: Error) => void; timer: NodeJS.Timeout }>();
  private opening?: Promise<OcrProvider | null>;
  provider: OcrProvider | null = null;

  constructor(private readonly script: string, private readonly gpu: () => boolean) {}

  get installed(): boolean { return ocrModels() !== null; }

  private start(): UtilityProcess {
    if (this.child) return this.child;
    const child = utilityProcess.fork(this.script, [], { serviceName: 'Kyora text reader', stdio: 'pipe' });
    child.stdout?.on('data', (d) => Log.vision.info(`[ocr] ${String(d).trim()}`));
    child.stderr?.on('data', (d) => { const t = String(d).trim(); if (!/W:onnxruntime/.test(t)) Log.vision.warn(`[ocr] ${t}`); });
    child.on('message', (reply: OcrReply) => {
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
        p.reject(new Error(`the text reader ended (code ${code})`));
        this.pending.delete(id);
      }
    });
    this.child = child;
    return child;
  }

  private ask(message: Ask, timeoutMs: number): Promise<OcrReply> {
    const child = this.start();
    const id = this.nextId++;
    return new Promise<OcrReply>((resolve, reject) => {
      const timer = setTimeout(() => {
        this.pending.delete(id);
        reject(new Error(`the text reader did not answer in ${Math.round(timeoutMs / 1000)} s`));
        child.kill();
      }, timeoutMs);
      this.pending.set(id, { resolve, reject, timer });
      child.postMessage({ ...message, id });
    }).then((reply) => {
      if (reply.error) throw new Error(reply.error);
      return reply;
    });
  }

  /** Open the models (once); null when they are not downloaded. */
  private open(): Promise<OcrProvider | null> {
    this.opening ??= (async () => {
      const models = ocrModels();
      if (!models) return null;
      const began = Date.now();
      const wanted: OcrProvider = process.platform === 'win32' && this.gpu() ? 'dml' : 'cpu';
      const threads = Math.max(1, Math.min(4, Math.floor(os.cpus().length / 4)));
      const r = await this.ask({ op: 'open', models, provider: wanted, threads }, 120_000);
      this.provider = r.provider ?? 'cpu';
      Log.vision.info(`Text reader ready on ${this.provider === 'dml' ? 'the GPU (DirectML)' : 'the CPU'} in ${((Date.now() - began) / 1000).toFixed(1)} s (${path.basename(models.detector)})`);
      return this.provider;
    })();
    this.opening.catch(() => { this.opening = undefined; });
    return this.opening;
  }

  /** The text in a picture, line by line in reading order ([] when nothing is readable or the models
   *  are not downloaded). */
  async read(p: Picture, options: ReadOptions = {}): Promise<ReadLine[]> {
    if (!(await this.open())) return [];
    const r = await this.ask({ op: 'read', width: p.width, height: p.height, data: p.data, order: p.order, options }, 60_000);
    return r.lines ?? [];
  }

  close() {
    this.child?.kill();
    this.child = undefined;
    this.opening = undefined;
  }
}
