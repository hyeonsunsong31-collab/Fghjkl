// Kyora's English neural voice (Voice/Kokoro/KokoroEngine.swift): Kokoro-82M, a British woman
// (Emma by default).
//
// The iPad ran the end-to-end Core ML conversion (kokoro_5s.mlmodelc) on the Neural Engine. The PC runs
// the same model's ONNX export (onnx-community/Kokoro-82M-v1.0-ONNX, full precision) with onnxruntime,
// behind the original's front end and post-processing:
//   text → the Core's KokoroPhonemizer (misaki GB gold, GB silver, US gold; the neural G2P for words
//   none of them has) → chunks of at most 126 tokens → the model, with the voice's 256-value style
//   (the very embedding files the iPad used: each the mean of its voice pack) → trailing artefacts
//   trimmed, joins faded in, 1/12 s of silence after each chunk → 24 kHz samples.
//
// The CPU by default: the RTX 4060's 8 GB belong to the language model and the recogniser, and a
// Ryzen 7 speaks a sentence several times faster than real time. DirectML is a setting.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import type { InferenceSession, Tensor } from 'onnxruntime-node';
import type { CoreAPI } from '../core/CoreAPI';
import { Log } from '../support/log';

export type KokoroProvider = 'cpu' | 'dml';
export type KokoroStatus =
  | { kind: 'notInstalled' }
  | { kind: 'loading' }
  | { kind: 'ready'; provider: KokoroProvider }
  | { kind: 'failed'; message: string };

type Ort = typeof import('onnxruntime-node');

/** The files of an installed voice, under models\Kokoro. */
export function kokoroFiles(dir: string) {
  return {
    model: path.join(dir, 'model.onnx'),
    vocab: path.join(dir, 'vocab_index.json'),
    /** Loaded in this order; later dictionaries never override earlier ones (the original's order). */
    lexicons: ['gb_gold.json', 'gb_silver.json', 'us_gold.json'].map((n) => path.join(dir, n)),
    g2pModel: path.join(dir, 'g2p', 'model.safetensors'),
    g2pVocab: path.join(dir, 'g2p_vocab.json'),
    voices: path.join(dir, 'voices'),
  };
}

export class KokoroEngine {
  static readonly britishVoices = ['bf_emma', 'bf_isabella', 'bf_alice', 'bf_lily'];
  static readonly defaultVoice = 'bf_emma';
  static readonly sampleRate = 24_000;
  /** KokoroPhonemizer.maxTokens: the model window, start and end pads included. */
  static readonly maxTokens = 128;

  status: KokoroStatus = { kind: 'notInstalled' };
  onStatus?: (status: KokoroStatus) => void;
  private ort?: Ort;
  private session?: InferenceSession;
  private inputs = { ids: 'input_ids', style: 'style', speed: 'speed' };
  private phonemizer?: string;
  private voices = new Map<string, Float32Array>();
  /** One synthesis at a time (the original is an actor). */
  private chain: Promise<unknown> = Promise.resolve();
  private loading?: Promise<void>;

  constructor(private readonly core: CoreAPI, readonly directory: string, private readonly options: { provider?: () => KokoroProvider; threads?: number } = {}) {}

  /** The model, the vocabulary and the default voice are on disk (KokoroEngine.isInstalled). */
  get installed(): boolean {
    const f = kokoroFiles(this.directory);
    return isFile(f.model) && isFile(f.vocab) && isFile(path.join(f.voices, `${KokoroEngine.defaultVoice}.json`));
  }

  get ready(): boolean { return this.status.kind === 'ready'; }
  get availableVoices(): string[] { return [...this.voices.keys()].sort(); }

  /** British voices whose files are missing (an install that predates a voice). */
  get missingVoices(): string[] {
    const dir = kokoroFiles(this.directory).voices;
    return KokoroEngine.britishVoices.filter((v) => !isFile(path.join(dir, `${v}.json`)));
  }

  private setStatus(s: KokoroStatus) {
    this.status = s;
    this.onStatus?.(s);
  }

  // Loading ------------------------------------------------------------------------------------------

  load(): Promise<void> {
    this.loading ??= this.loadNow().finally(() => { this.loading = undefined; });
    return this.loading;
  }

  private async loadNow() {
    this.setStatus({ kind: 'loading' });
    const began = Date.now();
    try {
      const f = kokoroFiles(this.directory);
      this.ort ??= await import('onnxruntime-node');
      // The front end in the Core: the dictionaries that are present, the vocabulary, the neural G2P.
      if (this.phonemizer) { await this.core.call('sys.free', { h: this.phonemizer }).catch(() => {}); this.phonemizer = undefined; }
      const created = await this.core.call<{ h: string }>('kokoro.create', {
        lexicons: f.lexicons.filter(isFile),
        vocabPath: f.vocab,
        ...(isFile(f.g2pModel) && isFile(f.g2pVocab) ? { g2pModelPath: f.g2pModel, g2pVocabPath: f.g2pVocab } : {}),
      });
      this.phonemizer = created.h;
      const info = await this.core.call<{ lexiconEntries: number; neuralG2P: boolean; g2pError?: string }>('kokoro.info', created);
      if (info.g2pError) Log.voice.warn(`Kokoro: neural G2P unavailable (${info.g2pError}); unknown words use the letter rules`);

      this.voices.clear();
      for (const file of safeList(f.voices).filter((n) => n.endsWith('.json'))) {
        try {
          const obj = JSON.parse(fs.readFileSync(path.join(f.voices, file), 'utf8'));
          if (Array.isArray(obj.embedding) && obj.embedding.length === 256) this.voices.set(file.slice(0, -5), Float32Array.from(obj.embedding));
        } catch { /* a damaged voice file: skip it */ }
      }
      if (!this.voices.size) throw new Error('No voices found');

      const wanted = this.options.provider?.() ?? 'cpu';
      const provider = await this.openSession(f.model, wanted);
      this.setStatus({ kind: 'ready', provider });
      // Warm up so the first real sentence is fast.
      const warm = await this.synthesizeNow('Ready.', KokoroEngine.defaultVoice, 1).catch(() => new Float32Array(0));
      Log.voice.info(`Kokoro ready on ${provider === 'dml' ? 'the GPU (DirectML)' : 'the CPU'} in ${((Date.now() - began) / 1000).toFixed(1)} s: ${this.voices.size} voices, ${info.lexiconEntries} dictionary words, neural G2P ${info.neuralG2P ? 'on' : 'off'}, warm-up ${warm.length} samples`);
    } catch (e: any) {
      const message = e?.message ?? String(e);
      this.setStatus({ kind: 'failed', message });
      throw e;
    }
  }

  /** Opens the model on the wanted device; DirectML that fails (or answers with silence) falls back to the CPU. */
  private async openSession(model: string, wanted: KokoroProvider): Promise<KokoroProvider> {
    const ort = this.ort!;
    const threads = this.options.threads ?? kokoroThreads();
    const open = (provider: KokoroProvider) => ort.InferenceSession.create(model, {
      executionProviders: [provider],
      graphOptimizationLevel: 'all',
      intraOpNumThreads: provider === 'cpu' ? threads : 1,
      interOpNumThreads: 1,
      logSeverityLevel: 3,
    });
    if (wanted === 'dml' && process.platform === 'win32') {
      try {
        this.session = await open('dml');
        this.bindInputs();
        const probe = await this.run([50, 83, 54, 156, 57, 135], this.voices.values().next().value!, 1);
        if (probe.length && probe.every(Number.isFinite)) return 'dml';
        Log.voice.warn('Kokoro: DirectML gave no usable audio; using the CPU');
      } catch (e: any) {
        Log.voice.warn(`Kokoro: DirectML unavailable (${e?.message ?? e}); using the CPU`);
      }
      await this.session?.release().catch(() => {});
    }
    this.session = await open('cpu');
    this.bindInputs();
    return 'cpu';
  }

  /** The export's input names (input_ids/style/speed; older exports say tokens/ref_s). */
  private bindInputs() {
    const names = this.session!.inputNames;
    const pick = (...options: string[]) => options.find((n) => names.includes(n)) ?? options[0];
    this.inputs = { ids: pick('input_ids', 'tokens'), style: pick('style', 'ref_s'), speed: pick('speed') };
  }

  async free() {
    await this.session?.release().catch(() => {});
    this.session = undefined;
    if (this.phonemizer) await this.core.call('sys.free', { h: this.phonemizer }).catch(() => {});
    this.phonemizer = undefined;
    this.setStatus({ kind: 'notInstalled' });
  }

  // Synthesis ----------------------------------------------------------------------------------------

  /** British English speech: mono float samples at 24 kHz (empty when there is nothing to say). */
  synthesize(text: string, voice: string, speed: number): Promise<Float32Array> {
    const next = this.chain.then(() => this.synthesizeNow(text, voice, speed));
    this.chain = next.catch(() => {});
    return next;
  }

  private async synthesizeNow(text: string, voice: string, speed: number): Promise<Float32Array> {
    if (!this.session || !this.phonemizer) throw new Error('Kokoro not loaded');
    const style = this.voices.get(voice) ?? this.voices.get(KokoroEngine.defaultVoice) ?? this.voices.values().next().value!;
    const chunks = await this.core.call<{ text: string; ids: number[] }[]>('kokoro.chunks', { h: this.phonemizer, text });
    const parts: Float32Array[] = [];
    let total = 0;
    const gap = Math.floor(KokoroEngine.sampleRate / 12);
    for (const chunk of chunks) {
      const audio = await this.run(chunk.ids, style, speed);
      if (total > 0) fadeIn(audio);
      parts.push(audio, new Float32Array(gap));   // a natural pause between sentences
      total += audio.length + gap;
    }
    const out = new Float32Array(total);
    let at = 0;
    for (const p of parts) { out.set(p, at); at += p.length; }
    return out;
  }

  private async run(ids: number[], style: Float32Array, speed: number): Promise<Float32Array> {
    const ort = this.ort!;
    const tokens = [0, ...ids.slice(0, KokoroEngine.maxTokens - 2), 0];
    const feeds: Record<string, Tensor> = {
      [this.inputs.ids]: new ort.Tensor('int64', BigInt64Array.from(tokens, (t) => BigInt(t)), [1, tokens.length]),
      [this.inputs.style]: new ort.Tensor('float32', style, [1, 256]),
      [this.inputs.speed]: new ort.Tensor('float32', Float32Array.of(speed), [1]),
    };
    const result = await this.session!.run(feeds);
    const output = result[this.session!.outputNames[0]];
    const samples = Float32Array.from(output.data as Float32Array);
    for (const t of Object.values(result)) t.dispose?.();
    return trimTrailingArtifacts(samples);
  }
}

/** The end-to-end model can emit a short burst of low-energy noise after speech; cut it (the original's rule). */
export function trimTrailingArtifacts(audio: Float32Array, sampleRate = KokoroEngine.sampleRate): Float32Array {
  const window = Math.floor(0.05 * sampleRate);
  if (!(audio.length > window * 2)) return audio;
  let end = audio.length;
  let i = audio.length - window;
  while (i > 0) {
    let energy = 0;
    for (let j = 0; j < window; j++) energy = Math.fround(energy + Math.fround(audio[i + j] * audio[i + j]));
    if (Math.sqrt(Math.fround(energy / window)) > 0.015) { end = i + window; break; }
    i -= Math.floor(window / 2);
  }
  const out = audio.slice(0, Math.min(end, audio.length));
  const fade = Math.min(out.length, Math.floor(sampleRate / 100));
  for (let k = 0; k < fade; k++) out[out.length - fade + k] *= Math.fround((fade - k) / fade);
  for (let k = 0; k < out.length; k++) out[k] = Math.max(-1, Math.min(1, out[k]));
  return out;
}

/** A 5 ms fade at the start of every chunk after the first. */
export function fadeIn(audio: Float32Array, sampleRate = KokoroEngine.sampleRate) {
  const n = Math.min(audio.length, Math.floor(sampleRate / 200));
  for (let i = 0; i < n; i++) audio[i] *= Math.fround(i / n);
}

/** CPU threads for the voice: a third of the logical processors (5 on a Ryzen 7's 16), 2–6. */
export function kokoroThreads(): number {
  const logical = os.availableParallelism?.() ?? os.cpus().length;
  return Math.max(2, Math.min(6, Math.floor(logical / 3)));
}

function isFile(p: string): boolean {
  try { return fs.statSync(p).isFile(); } catch { return false; }
}

function safeList(dir: string): string[] {
  try { return fs.readdirSync(dir); } catch { return []; }
}
