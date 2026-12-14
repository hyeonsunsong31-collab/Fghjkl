// SD-Turbo with onnxruntime (the fp16 ONNX models Microsoft prepared for WebNN: standard operators
// only, so DirectML runs every one of them): on the graphics card through DirectML on Windows — the
// faster adapter when a laptop has two — on the processor otherwise. Kyora runs it in a utility
// process (imageWorker.ts); the tests run it in place.
import fs from 'node:fs';
import { ClipTokenizer } from './clipTokenizer';
import { LATENT, VAE_SCALE, eulerStep, fromHalf, scaleInput, sigmas, startLatents, toHalf, toRGBA, trailingTimesteps } from './sdTurbo';

export type ImageProvider = 'cpu' | 'dml';
export interface ImageModels { textEncoder: string; unet: string; vaeDecoder: string; tokenizer: string }
export interface Generated { width: number; height: number; rgba: Uint8Array; ms: number }

type Ort = typeof import('onnxruntime-node');
type Session = import('onnxruntime-node').InferenceSession;

export class InProcessImageRunner {
  private ort?: Ort;
  private text?: Session;
  private unet?: Session;
  private vae?: Session;
  private tokenizer?: ClipTokenizer;
  provider: ImageProvider = 'cpu';
  deviceId = 0;

  get ready(): boolean { return !!this.text && !!this.unet && !!this.vae; }

  async open(models: ImageModels, provider: ImageProvider, threads: number): Promise<ImageProvider> {
    this.ort ??= await import('onnxruntime-node');
    const ort = this.ort;
    this.tokenizer = ClipTokenizer.fromJSON(fs.readFileSync(models.tokenizer, 'utf8'));
    // No CPU memory arena: it grows by doubling into single allocations of gigabytes, which Electron's
    // allocator (PartitionAlloc) refuses with a crash; tensor by tensor, the UNet runs in Electron too.
    const cpu = { executionProviders: ['cpu'], graphOptimizationLevel: 'all' as const, logSeverityLevel: 3 as const, intraOpNumThreads: threads, enableCpuMemArena: false };
    // DirectML runs without memory patterns, one node after another (as onnxruntime requires).
    const dml = (deviceId: number) => ({
      executionProviders: [{ name: 'dml' as const, deviceId }], graphOptimizationLevel: 'all' as const, logSeverityLevel: 3 as const,
      enableMemPattern: false, executionMode: 'sequential' as const, enableCpuMemArena: false,
    });
    if (provider === 'dml') {
      // A laptop has two graphics adapters (the processor's and the NVIDIA card): the faster one draws.
      // The decoder is the small network: one decode on each adapter decides.
      let best: { deviceId: number; ms: number } | null = null;
      const probe = new ort.Tensor('float32', new Float32Array(LATENT.channels * LATENT.height * LATENT.width), [1, LATENT.channels, LATENT.height, LATENT.width]);
      for (const deviceId of [0, 1, 2]) {
        let session: Session | undefined;
        try {
          session = await ort.InferenceSession.create(models.vaeDecoder, dml(deviceId));
          await session.run({ [session.inputNames[0]!]: probe });
          const began = performance.now();
          await session.run({ [session.inputNames[0]!]: probe });
          const ms = performance.now() - began;
          if (!best || ms < best.ms) best = { deviceId, ms };
        } catch {
          if (deviceId > 0) break; // no such adapter
        } finally {
          await session?.release().catch(() => undefined);
        }
      }
      // A software adapter (a PC or virtual machine without a real graphics card) can be slower than the
      // processor: past 1.5 s for one decode, the processor is timed too and the faster one draws.
      if (best && best.ms > 1500) {
        let session: Session | undefined;
        try {
          session = await ort.InferenceSession.create(models.vaeDecoder, cpu);
          await session.run({ [session.inputNames[0]!]: probe });
          const began = performance.now();
          await session.run({ [session.inputNames[0]!]: probe });
          if (performance.now() - began < best.ms) best = null;
        } catch { /* the adapter it is */ } finally {
          await session?.release().catch(() => undefined);
        }
      }
      if (best) {
        try {
          this.vae = await ort.InferenceSession.create(models.vaeDecoder, dml(best.deviceId));
          this.text = await ort.InferenceSession.create(models.textEncoder, dml(best.deviceId));
          this.unet = await ort.InferenceSession.create(models.unet, dml(best.deviceId));
          this.provider = 'dml';
          this.deviceId = best.deviceId;
          return this.provider;
        } catch {
          await this.close();
        }
      }
    }
    this.vae = await ort.InferenceSession.create(models.vaeDecoder, cpu);
    this.text = await ort.InferenceSession.create(models.textEncoder, cpu);
    this.unet = await ort.InferenceSession.create(models.unet, cpu);
    this.provider = 'cpu';
    return this.provider;
  }

  /** One 512×512 picture of `prompt` (the same seed draws the same picture). */
  async generate(prompt: string, seed: number, steps = 1): Promise<Generated> {
    const ort = this.ort!;
    if (!this.text || !this.unet || !this.vae || !this.tokenizer) throw new Error('the image model is not open');
    const began = performance.now();
    const ids = this.tokenizer.encode(prompt);
    const encoded = await this.text.run({ [this.text.inputNames[0]!]: new ort.Tensor('int32', ids, [1, 77]) });
    const hidden = encoded[this.text.outputNames[0]!]!;
    const times = trailingTimesteps(steps);
    const sg = sigmas(times);
    const shape = [1, LATENT.channels, LATENT.height, LATENT.width];
    let latents = startLatents(seed, sg[0]!);
    for (let k = 0; k < times.length; k++) {
      const feeds: Record<string, import('onnxruntime-node').Tensor> = {};
      for (const name of this.unet.inputNames) {
        if (/time/i.test(name)) feeds[name] = new ort.Tensor('float16', toHalf(Float32Array.of(times[k]!)) as Uint16Array, [1]);
        else if (/hidden|encoder/i.test(name)) feeds[name] = hidden;
        else feeds[name] = new ort.Tensor('float16', toHalf(scaleInput(latents, sg[k]!)) as Uint16Array, shape);
      }
      const out = await this.unet.run(feeds);
      const eps = fromHalf(out[this.unet.outputNames[0]!]!.data);
      latents = eulerStep(latents, eps, sg[k]!, sg[k + 1]!);
    }
    const scaled = new Float32Array(latents.length);
    for (let i = 0; i < latents.length; i++) scaled[i] = latents[i]! / VAE_SCALE;
    const decoded = await this.vae.run({ [this.vae.inputNames[0]!]: new ort.Tensor('float32', scaled, shape) });
    const image = decoded[this.vae.outputNames[0]!]!;
    const [, , height, width] = image.dims as number[];
    return { width: width!, height: height!, rgba: toRGBA(fromHalf(image.data), width!, height!), ms: performance.now() - began };
  }

  async close() {
    for (const s of [this.text, this.unet, this.vae]) await s?.release().catch(() => undefined);
    this.text = this.unet = this.vae = undefined;
  }
}
