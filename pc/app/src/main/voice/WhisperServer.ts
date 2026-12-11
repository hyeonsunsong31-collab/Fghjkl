// Runs whisper.cpp's whisper-server (the local replacement for Apple's on-device speech
// recognisers) and transcribes utterances through its /inference endpoint.
//
// Audio goes in as 16 kHz mono 16-bit WAV built in memory; the answer is verbose_json, which
// carries per-token probabilities (the recogniser's confidence, like SFTranscriptionSegment's),
// each segment's no-speech probability and the language probabilities (Korean or English).
import { spawn, type ChildProcess } from 'node:child_process';
import { EventEmitter } from 'node:events';
import path from 'node:path';
import { Log } from '../support/log';
import { freePort, helpFlags } from '../support/net';
import { readyOrNot } from '../support/serverReady';

export interface WhisperConfig {
  binary: string;
  model: string;
  /** Silero VAD model (ggml) for whisper's own speech check: noise and music never become words. */
  vadModel?: string;
  threads?: number;
  /** Run on the GPU (CUDA/Vulkan build); false adds --no-gpu. */
  gpu: boolean;
  flashAttention?: boolean;
  label: string;
  /** Folders searched for the libraries the server loads (CUDA's, when they are not beside it). */
  extraPath?: string[];
}

export interface WhisperSegment {
  text: string;
  avgLogprob: number;
  noSpeechProb: number;
  /** Probabilities of the segment's text tokens. */
  probabilities: number[];
}

export interface WhisperResult {
  text: string;
  /** Short code of the language the text is in ('ko', 'en', …). */
  language: string;
  /** Detected language probabilities by short code (whisper.cpp ≥ 1.7.6), or empty. */
  languageProbabilities: Record<string, number>;
  /** Mean probability of the text tokens (0…1), 0 when there were none. */
  confidence: number;
  segments: WhisperSegment[];
  /** Wall-clock seconds the server took. */
  elapsed: number;
  /** Seconds of audio transcribed. */
  audioSeconds: number;
}

export class WhisperError extends Error {
  constructor(message: string, readonly status?: number) { super(message); }
}

const FULL_TO_SHORT: Record<string, string> = {
  korean: 'ko', english: 'en', japanese: 'ja', chinese: 'zh', german: 'de', french: 'fr', spanish: 'es', russian: 'ru',
};

/** whisper.cpp reports the used language by its full name and the probabilities by short code. */
export function shortLanguage(name: string | undefined): string {
  const n = (name ?? '').toLowerCase();
  return FULL_TO_SHORT[n] ?? n;
}

/** A WAV file (16-bit PCM, mono) of float samples. */
export function wavFile(samples: Float32Array, sampleRate = 16_000): Uint8Array {
  const data = samples.length * 2;
  const buf = Buffer.alloc(44 + data);
  buf.write('RIFF', 0, 'ascii');
  buf.writeUInt32LE(36 + data, 4);
  buf.write('WAVE', 8, 'ascii');
  buf.write('fmt ', 12, 'ascii');
  buf.writeUInt32LE(16, 16);
  buf.writeUInt16LE(1, 20); // PCM
  buf.writeUInt16LE(1, 22); // mono
  buf.writeUInt32LE(sampleRate, 24);
  buf.writeUInt32LE(sampleRate * 2, 28);
  buf.writeUInt16LE(2, 32);
  buf.writeUInt16LE(16, 34);
  buf.write('data', 36, 'ascii');
  buf.writeUInt32LE(data, 40);
  for (let i = 0; i < samples.length; i++) {
    const s = Math.max(-1, Math.min(1, samples[i]));
    buf.writeInt16LE(Math.round(s < 0 ? s * 0x8000 : s * 0x7fff), 44 + i * 2);
  }
  return new Uint8Array(buf.buffer, buf.byteOffset, buf.length);
}

/** Parses whisper-server's verbose_json answer. */
export function parseVerbose(j: any, elapsed: number, audioSeconds: number): WhisperResult {
  const segments: WhisperSegment[] = Array.isArray(j?.segments) ? j.segments.map((s: any) => {
    const words: any[] = Array.isArray(s?.words) ? s.words : [];
    const probabilities = words.map((w) => Number(w?.probability)).filter((p) => Number.isFinite(p));
    return {
      text: String(s?.text ?? ''),
      avgLogprob: Number.isFinite(Number(s?.avg_logprob)) ? Number(s.avg_logprob) : 0,
      noSpeechProb: Number.isFinite(Number(s?.no_speech_prob)) ? Number(s.no_speech_prob) : 0,
      probabilities,
    };
  }) : [];
  const all = segments.flatMap((s) => s.probabilities);
  const confidence = all.length ? all.reduce((a, b) => a + b, 0) / all.length : 0;
  const languageProbabilities: Record<string, number> = {};
  if (j?.language_probabilities && typeof j.language_probabilities === 'object') {
    for (const [k, v] of Object.entries(j.language_probabilities)) if (Number.isFinite(Number(v))) languageProbabilities[k] = Number(v);
  }
  return {
    text: String(j?.text ?? segments.map((s) => s.text).join('')).trim(),
    language: shortLanguage(j?.language),
    languageProbabilities,
    confidence,
    segments,
    elapsed,
    audioSeconds,
  };
}

/** The last `n` lines of a server's output, without the model-loading details that fill it. */
export function lastLines(text: string, n: number): string {
  return text.split(/\r?\n/).filter((l) => l.trim() && !/^whisper_(vad_)?init|^whisper_model_load|^whisper_backend_init|: +(n_|encoder_|decoder_|lstm_|final_conv)/.test(l)).slice(-n).join('\n');
}

/** What whisper.cpp says about its GPU while loading: "whisper_backend_init_gpu: using CUDA0 backend"
 *  or "…: no GPU found" (a GPU build that found none runs on the CPU). Undefined for other lines. */
export function gpuLine(line: string): string | null | undefined {
  const used = /whisper_backend_init_gpu: using (\S+) backend/.exec(line);
  if (used) return used[1];
  if (/whisper_backend_init_gpu: no GPU found/.test(line)) return null;
  return undefined;
}

/** One whisper-server process. Emits 'status' (text) whenever its state changes, 'launch' when a
 *  start attempt begins, and 'gave-up' (why) when it keeps failing: the runtime then tries another engine. */
export class WhisperServer extends EventEmitter {
  private proc?: ChildProcess;
  private port = 0;
  private config?: WhisperConfig;
  private stopping = false;
  private crashes: number[] = [];
  /** Exits in a row before the server was ready. */
  private loadFailures = 0;
  private startPromise?: Promise<void>;
  private caps = new Set<string>();
  status = 'stopped';
  ready = false;
  /** A restart, or a switch to another engine, is on its way. */
  retrying = false;
  /** The GPU the server runs on ("CUDA0"), null when a GPU build found none, undefined before it says. */
  gpuDevice: string | null | undefined;
  logTail = '';
  /** Exponential averages of the inference time and of the audio length per request. */
  private elapsedAverage = 0;
  private audioAverage = 0;
  requests = 0;
  failures = 0;

  get baseURL(): string { return `http://127.0.0.1:${this.port}`; }
  get currentConfig(): WhisperConfig | undefined { return this.config; }
  get starting(): Promise<void> | undefined { return this.startPromise; }
  /** The configuration's label, corrected when its GPU build found no GPU. */
  get label(): string {
    const c = this.config;
    if (!c) return '';
    return c.gpu && this.gpuDevice === null ? c.label.replace(/ · GPU$/, '') + ' · CPU (no GPU found)' : c.label;
  }

  private setStatus(s: string) { this.status = s; this.emit('status', s); }
  /** No speech model on disk yet (before the first-boot download): the HUD says so instead of "loading". */
  noteNotInstalled() { if (!this.proc) this.setStatus('not installed'); }

  static capabilities(binary: string): Promise<Set<string>> {
    return helpFlags(binary, (b) => new Promise<string>((resolve) => {
      let out = '';
      const p = spawn(b, ['--help'], { stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true });
      p.stdout?.on('data', (d) => { out += d; });
      p.stderr?.on('data', (d) => { out += d; });
      const t = setTimeout(() => { p.kill(); resolve(out); }, 15_000);
      p.on('close', () => { clearTimeout(t); resolve(out); });
      p.on('error', () => { clearTimeout(t); resolve(out); });
    }));
  }

  static args(c: WhisperConfig, port: number, caps: Set<string>): string[] {
    const has = (...f: string[]) => caps.size === 0 ? true : f.some((x) => caps.has(x));
    const a = ['-m', c.model, '--host', '127.0.0.1', '--port', String(port), '-t', String(c.threads ?? 4)];
    if (!c.gpu) a.push('-ng');
    // Newer builds enable flash attention by default and only know --no-flash-attn.
    if (c.flashAttention !== false && caps.has('--flash-attn') && !caps.has('--no-flash-attn')) a.push('-fa');
    if (c.flashAttention === false && caps.has('--no-flash-attn')) a.push('--no-flash-attn');
    // Suppress non-speech tokens ("(음악)", "♪"), as Apple's recognisers never return them.
    if (has('--suppress-nst', '-sns')) a.push('-sns');
    if (c.vadModel && has('--vad')) a.push('--vad', '-vm', c.vadModel);
    return a;
  }

  /** Start with a configuration (a fresh start: earlier failures are forgotten). */
  start(config: WhisperConfig, timeoutMs = 120_000): Promise<void> {
    this.crashes = [];
    this.loadFailures = 0;
    return this.attempt(config, timeoutMs);
  }

  private attempt(config: WhisperConfig, timeoutMs = 120_000): Promise<void> {
    this.config = config;
    this.stopping = false;
    this.retrying = false;
    this.startPromise = this.launch(timeoutMs);
    this.emit('launch');
    return this.startPromise;
  }

  private async launch(timeoutMs: number): Promise<void> {
    const c = this.config!;
    this.port = await freePort();
    this.ready = false;
    this.gpuDevice = undefined;
    this.setStatus(`loading ${c.label}`);
    this.caps = await WhisperServer.capabilities(c.binary);
    const args = WhisperServer.args(c, this.port, this.caps);
    Log.voice.info(`whisper-server ${args.map((x) => (x.includes(' ') ? `"${x}"` : x)).join(' ')}`);
    // Windows spells it "Path": the same key is changed, never a second one added.
    const pathKey = Object.keys(process.env).find((k) => k.toUpperCase() === 'PATH') ?? 'PATH';
    const env = c.extraPath?.length ? { ...process.env, [pathKey]: [...c.extraPath, process.env[pathKey] ?? ''].join(path.delimiter) } : process.env;
    const proc = spawn(c.binary, args, { stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true, env });
    this.proc = proc;
    let becameReady = false;
    let partial = '';
    const onOutput = (d: Buffer) => {
      const text = d.toString('utf8');
      this.logTail = (this.logTail + text).slice(-12_000);
      if (this.gpuDevice !== undefined || !c.gpu) return;
      const lines = (partial + text).split('\n');
      partial = lines.pop()!.slice(-2000);
      for (const line of lines) {
        const gpu = gpuLine(line);
        if (gpu === undefined) continue;
        this.gpuDevice = gpu;
        if (gpu === null) Log.voice.warn('whisper-server: its GPU build found no GPU and runs on the CPU (the graphics driver may need an update)');
        break;
      }
    };
    proc.stdout?.on('data', onOutput);
    proc.stderr?.on('data', onOutput);
    proc.on('exit', (code, signal) => {
      if (this.proc !== proc) return;
      this.proc = undefined;
      this.ready = false;
      if (this.stopping) { this.setStatus('stopped'); return; }
      Log.voice.error(`whisper-server exited (${code ?? signal}); last output:\n${lastLines(this.logTail, 12)}`);
      this.setStatus('crashed');
      const now = Date.now();
      this.crashes = this.crashes.filter((t) => now - t < 300_000);
      this.crashes.push(now);
      this.loadFailures = becameReady ? 0 : this.loadFailures + 1;
      // The same failure twice before it was ready, or four crashes in five minutes: this build does
      // not work on this PC: the runtime moves to the next one (the CPU build after the GPU one).
      if (this.loadFailures >= 2 || this.crashes.length > 3) {
        this.retrying = this.listenerCount('gave-up') > 0;
        this.emit('gave-up', becameReady ? `it stopped ${this.crashes.length} times in five minutes` : `it stopped twice while starting (exit ${code ?? signal})`, c.binary);
        return;
      }
      this.retrying = true;
      setTimeout(() => { if (!this.stopping && this.config) void this.attempt(this.config).catch(() => {}); }, 1500);
    });
    proc.on('error', (e) => Log.voice.error(`whisper-server failed to start: ${e.message}`));

    const deadline = Date.now() + timeoutMs;
    while (Date.now() < deadline) {
      if (this.proc !== proc) throw new WhisperError(`whisper-server stopped while loading: ${this.logTail.slice(-600)}`);
      try {
        const r = await fetch(`${this.baseURL}/health`, { signal: AbortSignal.timeout(2000) });
        // 404: a build without /health (it listens only once the model is loaded).
        if (r.ok || r.status === 404) {
          // One second of silence, past the server's VAD (which would find nothing in it and skip
          // the model): loads the GPU kernels, gives the first time measurement, and leaves the
          // server a spectrogram — builds before mid-2025 crash working out language probabilities
          // for a request their VAD empties while they have never computed one.
          try {
            await this.request(new Float32Array(16_000), { language: 'en', vad: false, signal: AbortSignal.timeout(180_000) });
          } catch (e: any) {
            if (this.proc !== proc) throw new WhisperError(`whisper-server stopped on its first request: ${this.logTail.slice(-600)}`);
            Log.voice.warn(`whisper-server warm-up failed: ${e?.message ?? e}`);
          }
          if (this.proc !== proc) throw new WhisperError(`whisper-server stopped on its first request: ${this.logTail.slice(-600)}`);
          this.ready = true;
          becameReady = true;
          this.loadFailures = 0;
          this.setStatus(`ready ${this.label}`);
          Log.voice.info(`whisper-server ready (${this.label}) on port ${this.port}${this.requests ? `, first pass ${this.elapsedAverage.toFixed(2)} s` : ''}`);
          return;
        }
      } catch { /* not listening yet */ }
      await new Promise((r) => setTimeout(r, 300));
    }
    proc.kill();
    throw new WhisperError(`whisper-server did not become ready in ${Math.round(timeoutMs / 1000)} s`);
  }

  /** Ready, or once starting ends (following a restart after a crash, or a switch to the CPU build). */
  whenReady(timeoutMs = 15_000): Promise<boolean> {
    return readyOrNot(this, timeoutMs);
  }

  async stop(): Promise<void> {
    this.stopping = true;
    this.retrying = false;
    const proc = this.proc;
    if (!proc) return;
    await new Promise<void>((resolve) => {
      const t = setTimeout(() => { proc.kill('SIGKILL'); resolve(); }, 3000);
      proc.once('exit', () => { clearTimeout(t); resolve(); });
      proc.kill();
    });
  }

  /** Expected seconds to transcribe `audioSeconds` of audio (0 before the first measurement).
   *  Whisper always encodes a 30 s window, so most of the time is fixed; decoding grows with the words. */
  expectedSeconds(audioSeconds: number): number {
    if (!this.requests) return 0;
    return this.elapsedAverage * (0.7 + 0.3 * audioSeconds / Math.max(1, this.audioAverage));
  }

  private noteTiming(elapsed: number, audioSeconds: number) {
    this.requests++;
    this.elapsedAverage = this.requests === 1 ? elapsed : this.elapsedAverage * 0.8 + elapsed * 0.2;
    this.audioAverage = this.requests === 1 ? audioSeconds : this.audioAverage * 0.8 + audioSeconds * 0.2;
  }

  /** Transcribes 16 kHz mono samples. `language` is 'ko', 'en' or 'auto'. */
  async transcribe(samples: Float32Array, opts: { language: string; prompt?: string; signal?: AbortSignal }): Promise<WhisperResult> {
    if (!(await this.whenReady())) throw new WhisperError(`speech recogniser is not running (${this.status})`);
    return this.request(samples, opts);
  }

  /** The form whisper-server's /inference takes for one request. */
  static form(samples: Float32Array, opts: { language: string; prompt?: string; vad?: boolean }): FormData {
    const form = new FormData();
    form.append('file', new Blob([wavFile(samples) as Uint8Array<ArrayBuffer>], { type: 'audio/wav' }), 'utterance.wav');
    form.append('response_format', 'verbose_json');
    form.append('language', opts.language);
    form.append('temperature', '0');
    form.append('temperature_inc', '0.2');
    // The language probabilities take a second pass of the encoder and are only read when whisper
    // chooses the language; with a fixed language they are left out (older builds also crash making
    // them for audio their VAD finds no speech in).
    if (opts.language !== 'auto') form.append('no_language_probabilities', 'true');
    if (opts.vad === false) form.append('vad', 'false');
    if (opts.prompt) form.append('prompt', opts.prompt);
    return form;
  }

  private async request(samples: Float32Array, opts: { language: string; prompt?: string; signal?: AbortSignal; vad?: boolean }): Promise<WhisperResult> {
    const form = WhisperServer.form(samples, opts);
    const began = performance.now();
    let response: Response;
    try {
      response = await fetch(`${this.baseURL}/inference`, { method: 'POST', body: form, signal: opts.signal });
    } catch (e: any) {
      if (opts.signal?.aborted) throw e;
      this.failures++;
      throw new WhisperError(`whisper-server unreachable: ${e?.message ?? e}`);
    }
    const text = await response.text();
    if (!response.ok) {
      this.failures++;
      throw new WhisperError(`whisper-server ${response.status}: ${text.slice(0, 300)}`, response.status);
    }
    let j: any;
    try { j = JSON.parse(text); } catch { this.failures++; throw new WhisperError(`whisper-server answered: ${text.slice(0, 200)}`); }
    if (j?.error) { this.failures++; throw new WhisperError(`whisper-server: ${String(j.error)}`); }
    const elapsed = (performance.now() - began) / 1000;
    const audioSeconds = samples.length / 16_000;
    this.noteTiming(elapsed, audioSeconds);
    this.failures = 0;
    return parseVerbose(j, elapsed, audioSeconds);
  }
}
