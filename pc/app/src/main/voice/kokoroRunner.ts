// Runs Kokoro's network (onnxruntime). onnxruntime-node computes on the thread that calls it, so in
// Kyora's main process every sentence would stop the app — the desktop, input, IPC — while it is being
// made. The app runs it in Electron's utility process instead (KokoroProcess.ts, kokoroWorker.ts);
// this in-process runner is what that process uses, and what the tests use.
import type { InferenceSession, Tensor } from 'onnxruntime-node';

export type KokoroProvider = 'cpu' | 'dml';

export interface KokoroRunner {
  /** Opens the model on a device (replacing any open one). */
  open(model: string, provider: KokoroProvider, threads: number): Promise<void>;
  /** One window of tokens (pads included) → the network's raw 24 kHz samples. */
  run(tokens: number[], style: Float32Array, speed: number): Promise<Float32Array>;
  close(): Promise<void>;
}

/** A failure of the process that runs the network (not of one sentence): open it again. */
export class KokoroRunnerLost extends Error {
  readonly lost = true;
}

export class InProcessKokoroRunner implements KokoroRunner {
  private ort?: typeof import('onnxruntime-node');
  private session?: InferenceSession;
  private inputs = { ids: 'input_ids', style: 'style', speed: 'speed' };

  async open(model: string, provider: KokoroProvider, threads: number): Promise<void> {
    this.ort ??= await import('onnxruntime-node');
    await this.close();
    this.session = await this.ort.InferenceSession.create(model, {
      executionProviders: [provider],
      graphOptimizationLevel: 'all',
      intraOpNumThreads: provider === 'cpu' ? threads : 1,
      interOpNumThreads: 1,
      logSeverityLevel: 3,
    });
    // The export's input names (input_ids/style/speed; older exports say tokens/ref_s).
    const names = this.session.inputNames;
    const pick = (...options: string[]) => options.find((n) => names.includes(n)) ?? options[0];
    this.inputs = { ids: pick('input_ids', 'tokens'), style: pick('style', 'ref_s'), speed: pick('speed') };
  }

  async run(tokens: number[], style: Float32Array, speed: number): Promise<Float32Array> {
    const ort = this.ort;
    const session = this.session;
    if (!ort || !session) throw new Error('Kokoro model not open');
    const feeds: Record<string, Tensor> = {
      [this.inputs.ids]: new ort.Tensor('int64', BigInt64Array.from(tokens, (t) => BigInt(t)), [1, tokens.length]),
      [this.inputs.style]: new ort.Tensor('float32', style, [1, 256]),
      [this.inputs.speed]: new ort.Tensor('float32', Float32Array.of(speed), [1]),
    };
    const result = await session.run(feeds);
    const samples = Float32Array.from(result[session.outputNames[0]].data as Float32Array);
    for (const t of Object.values(result)) t.dispose?.();
    return samples;
  }

  async close(): Promise<void> {
    const session = this.session;
    this.session = undefined;
    await session?.release().catch(() => {});
  }
}

/** Messages between the app and the utility process. */
export type KokoroRequest =
  | { id: number; op: 'open'; model: string; provider: KokoroProvider; threads: number }
  | { id: number; op: 'run'; tokens: number[]; style: Float32Array; speed: number }
  | { id: number; op: 'close' };
export type KokoroReply = { id: number; samples?: Float32Array; error?: string };
