// Runs llama.cpp's llama-server (the local replacement for Apple Intelligence and the on-device
// Qwen runtime) and talks to its OpenAI-compatible API with streaming.
import { spawn, type ChildProcess } from 'node:child_process';
import { EventEmitter } from 'node:events';
import { Log } from '../support/log';
import { freePort, helpFlags } from '../support/net';
import { readyOrNot } from '../support/serverReady';

export interface LlamaConfig {
  binary: string;
  model: string;
  mmproj?: string;
  /** Keep the vision projector on the CPU (saves VRAM; pictures take a little longer). */
  mmprojOnCpu?: boolean;
  contextSize: number;
  /** Layers on the GPU (99 = all); with `fit` the server decides what fits. */
  gpuLayers: number;
  fit?: boolean;
  fitMarginMiB?: number;
  flashAttention: boolean;
  kvQuant?: 'f16' | 'q8_0' | 'q4_0';
  threads?: number;
  parallel?: number;
  extraArgs?: string[];
  label: string;
}

export interface Timings { promptPerSecond: number; predictedPerSecond: number; promptN: number; predictedN: number }

export class LlamaServerError extends Error {
  constructor(message: string, readonly status?: number, readonly body?: string) { super(message); }
  get contextOverflow(): boolean {
    return /context|exceed|too long|n_ctx/i.test(this.body ?? this.message) && (this.status === 400 || this.status === 500);
  }
}

export interface Device { name: string; description: string; totalMiB: number; freeMiB: number }

/** The devices `llama-server --list-devices` printed ("  CUDA0: NVIDIA GeForce RTX 4060 Laptop GPU
 *  (8188 MiB, 7027 MiB free)", or "  (none)"); null when the output has no device list. */
export function parseDeviceList(out: string): Device[] | null {
  const lines = out.split(/\r?\n/);
  const start = lines.findIndex((l) => l.trim() === 'Available devices:');
  if (start < 0) return null;
  const devices: Device[] = [];
  for (const line of lines.slice(start + 1)) {
    const m = /^\s+([^\s:]+):\s+(.*?)\s+\((\d+) MiB, (\d+) MiB free\)\s*$/.exec(line);
    if (m) devices.push({ name: m[1], description: m[2], totalMiB: Number(m[3]), freeMiB: Number(m[4]) });
  }
  return devices;
}

/** One llama-server process. Emits 'status' (text) whenever its state changes, 'launch' when a start
 *  attempt begins, and 'gave-up' (why) when it keeps failing: the runtime then tries another engine. */
export class LlamaServer extends EventEmitter {
  private proc?: ChildProcess;
  private port = 0;
  private config?: LlamaConfig;
  private stopping = false;
  private crashes: number[] = [];
  /** Exits in a row before the model finished loading. */
  private loadFailures = 0;
  private startPromise?: Promise<void>;
  status = 'stopped';
  ready = false;
  /** A restart, or a switch to another engine, is on its way. */
  retrying = false;
  /** Measured generation speed (exponential average over requests), tokens per second. */
  tokensPerSecond = 0;
  promptTokensPerSecond = 0;
  logTail = '';

  get baseURL(): string { return `http://127.0.0.1:${this.port}`; }
  get currentConfig(): LlamaConfig | undefined { return this.config; }
  get starting(): Promise<void> | undefined { return this.startPromise; }
  /** The loaded model reads pictures (a vision projector is loaded with it). */
  get canSee(): boolean { return !!this.config?.mmproj; }

  private setStatus(s: string) { this.status = s; this.emit('status', s); }

  /** Flags this llama-server build understands (from --help), so one manifest fits several builds.
   *  Read once the output has ended (the process can exit before its output is all in). */
  static capabilities(binary: string): Promise<Set<string>> {
    return helpFlags(binary, (b) => new Promise<string>((resolve) => {
      let out = '';
      const p = spawn(b, ['--help'], { stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true });
      p.stdout?.on('data', (d) => { out += d; });
      p.stderr?.on('data', (d) => { out += d; });
      // A first start can be slow: the virus scanner looks at a new program before it runs.
      const t = setTimeout(() => { p.kill(); resolve(out); }, 30_000);
      p.on('close', () => { clearTimeout(t); resolve(out); });
      p.on('error', () => { clearTimeout(t); resolve(out); });
    }));
  }

  /** The command line. The basics every build has always go in; newer options only when this build's
   *  --help lists them (b13086, for one, has no --no-webui, and its -fa wants a value). */
  static args(c: LlamaConfig, port: number, caps: Set<string>): string[] {
    const has = (f: string) => caps.has(f);
    const a = ['-m', c.model, '--host', '127.0.0.1', '--port', String(port), '-c', String(c.contextSize), '--jinja',
      '-ngl', String(c.gpuLayers), '--parallel', String(c.parallel ?? 1)];
    if (has('--no-webui')) a.push('--no-webui');
    if (c.flashAttention && has('--flash-attn')) a.push('--flash-attn', 'on');
    if (c.kvQuant && c.kvQuant !== 'f16' && has('--cache-type-k') && has('--cache-type-v')) a.push('-ctk', c.kvQuant, '-ctv', c.kvQuant);
    if (c.mmproj) { a.push('--mmproj', c.mmproj); if (c.mmprojOnCpu && has('--no-mmproj-offload')) a.push('--no-mmproj-offload'); }
    if (c.threads) a.push('-t', String(c.threads));
    if (c.fit && has('--fit')) {
      a.push('--fit', 'on');
      if (has('--fit-target')) a.push('--fit-target', String(c.fitMarginMiB ?? 768));
    }
    if (has('--reasoning-format')) a.push('--reasoning-format', 'deepseek');
    if (c.extraArgs) a.push(...c.extraArgs);
    return a;
  }

  /** The GPUs (and other offload devices) this build can use, from `--list-devices`: a CUDA build
   *  without a working driver lists none and would run on the CPU. Null when the build can't say. */
  static async listDevices(binary: string): Promise<Device[] | null> {
    if (!(await LlamaServer.capabilities(binary)).has('--list-devices')) return null;
    return new Promise((resolve) => {
      let out = '';
      const p = spawn(binary, ['--list-devices'], { stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true });
      p.stdout?.on('data', (d) => { out += d; });
      p.stderr?.on('data', (d) => { out += d; });
      const t = setTimeout(() => { p.kill(); resolve(null); }, 30_000);
      p.on('close', () => { clearTimeout(t); resolve(parseDeviceList(out)); });
      p.on('error', () => { clearTimeout(t); resolve(null); });
    });
  }

  /** Start with a configuration (a fresh start: earlier failures are forgotten). */
  start(config: LlamaConfig, timeoutMs = 240_000): Promise<void> {
    this.crashes = [];
    this.loadFailures = 0;
    return this.attempt(config, timeoutMs);
  }

  private attempt(config: LlamaConfig, timeoutMs = 240_000): Promise<void> {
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
    this.setStatus(`loading ${c.label}`);
    const caps = await LlamaServer.capabilities(c.binary);
    const args = LlamaServer.args(c, this.port, caps);
    Log.llm.info(`llama-server ${args.map((x) => (x.includes(' ') ? `"${x}"` : x)).join(' ')}`);
    const proc = spawn(c.binary, args, { stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true });
    this.proc = proc;
    let becameReady = false;
    const onOutput = (d: Buffer) => { this.logTail = (this.logTail + d.toString('utf8')).slice(-12_000); };
    proc.stdout?.on('data', onOutput);
    proc.stderr?.on('data', onOutput);
    const exited = new Promise<number | null>((resolve) => proc.on('exit', (code) => resolve(code)));
    proc.on('exit', (code, signal) => {
      if (this.proc !== proc) return;
      this.proc = undefined;
      this.ready = false;
      if (this.stopping) { this.setStatus('stopped'); return; }
      Log.llm.error(`llama-server exited (${code ?? signal}); last output:\n${this.logTail.slice(-2000)}`);
      this.setStatus('crashed');
      const now = Date.now();
      this.crashes = this.crashes.filter((t) => now - t < 300_000);
      this.crashes.push(now);
      this.loadFailures = becameReady ? 0 : this.loadFailures + 1;
      // The same failure twice while loading, or four crashes in five minutes: this engine does not
      // work on this PC (a driver, a missing library): the runtime moves to the next one.
      if (this.loadFailures >= 2 || this.crashes.length > 3) {
        this.retrying = this.listenerCount('gave-up') > 0;
        this.emit('gave-up', becameReady ? `it stopped ${this.crashes.length} times in five minutes` : `it stopped twice while loading (exit ${code ?? signal})`, c.binary);
        return;
      }
      this.retrying = true;
      setTimeout(() => { if (!this.stopping && this.config) void this.attempt(this.config).catch(() => {}); }, 2000);
    });
    proc.on('error', (e) => Log.llm.error(`llama-server failed to start: ${e.message}`));

    const deadline = Date.now() + timeoutMs;
    while (Date.now() < deadline) {
      if (!this.proc || this.proc !== proc) {
        const code = await Promise.race([exited, new Promise<null>((r) => setTimeout(() => r(null), 50))]);
        throw new LlamaServerError(`llama-server stopped while loading (exit ${code}): ${this.logTail.slice(-600)}`);
      }
      try {
        const r = await fetch(`${this.baseURL}/health`, { signal: AbortSignal.timeout(2000) });
        if (r.ok) {
          this.ready = true;
          becameReady = true;
          this.loadFailures = 0;
          this.setStatus(`ready ${c.label}`);
          Log.llm.info(`llama-server ready (${c.label}) on port ${this.port}`);
          return;
        }
      } catch { /* not listening yet */ }
      await new Promise((r) => setTimeout(r, 400));
    }
    proc.kill();
    throw new LlamaServerError(`llama-server did not become ready in ${Math.round(timeoutMs / 1000)} s`);
  }

  /** Ready, or once loading ends (following a restart after a crash, or a switch to another engine). */
  whenReady(timeoutMs = 600_000): Promise<boolean> {
    return readyOrNot(this, timeoutMs);
  }

  async stop(): Promise<void> {
    this.stopping = true;
    this.retrying = false;
    const proc = this.proc;
    if (!proc) return;
    await new Promise<void>((resolve) => {
      const t = setTimeout(() => { proc.kill('SIGKILL'); resolve(); }, 4000);
      proc.once('exit', () => { clearTimeout(t); resolve(); });
      proc.kill();
    });
  }

  private noteTimings(t: any) {
    if (!t) return;
    const pps = Number(t.predicted_per_second), prompt = Number(t.prompt_per_second);
    if (Number.isFinite(pps) && pps > 0 && Number(t.predicted_n) >= 8) this.tokensPerSecond = this.tokensPerSecond ? this.tokensPerSecond * 0.7 + pps * 0.3 : pps;
    if (Number.isFinite(prompt) && prompt > 0 && Number(t.prompt_n) >= 32) this.promptTokensPerSecond = this.promptTokensPerSecond ? this.promptTokensPerSecond * 0.7 + prompt * 0.3 : prompt;
  }

  /**
   * Seconds a generation of `tokens` may take: the original deadline, or longer when this PC
   * generates more slowly than that allows (measured speed × 1.3 margin).
   */
  deadline(baseSeconds: number, tokens: number, promptTokens = 1500): number {
    const tps = this.tokensPerSecond || 0;
    const pps = this.promptTokensPerSecond || 0;
    if (!tps) return Math.max(baseSeconds, 90); // first request on this PC: no measurement yet
    const needed = (tokens / tps + (pps ? promptTokens / pps : 2)) * 1.3 + 3;
    return Math.max(baseSeconds, needed);
  }

  /** Streams a chat completion; yields every SSE chunk (OpenAI shape). */
  async *chatStream(body: Record<string, unknown>, signal?: AbortSignal): AsyncGenerator<any> {
    if (!(await this.whenReady())) throw new LlamaServerError(`language model is not running (${this.status})`);
    const response = await fetch(`${this.baseURL}/v1/chat/completions`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ ...body, stream: true, timings_per_token: false }),
      signal,
    });
    if (!response.ok || !response.body) {
      const text = await response.text().catch(() => '');
      throw new LlamaServerError(`llama-server ${response.status}: ${text.slice(0, 300)}`, response.status, text);
    }
    const reader = response.body.getReader();
    const decoder = new TextDecoder();
    let buffer = '';
    try {
      for (;;) {
        const { value, done } = await reader.read();
        if (done) break;
        buffer += decoder.decode(value, { stream: true });
        let nl: number;
        while ((nl = buffer.indexOf('\n')) >= 0) {
          const line = buffer.slice(0, nl).trim();
          buffer = buffer.slice(nl + 1);
          if (!line.startsWith('data:')) continue;
          const data = line.slice(5).trim();
          if (data === '[DONE]') return;
          let chunk: any;
          try { chunk = JSON.parse(data); } catch { continue; }
          if (chunk.error) throw new LlamaServerError(String(chunk.error.message ?? chunk.error), chunk.error.code, JSON.stringify(chunk.error));
          if (chunk.timings) this.noteTimings(chunk.timings);
          yield chunk;
        }
      }
    } finally {
      try { await reader.cancel(); } catch { /* already closed */ }
    }
  }

  /** A complete (non-streamed) chat completion: the message content and the timings. */
  async chat(body: Record<string, unknown>, signal?: AbortSignal): Promise<{ content: string; reasoning: string }> {
    let content = '';
    let reasoning = '';
    for await (const chunk of this.chatStream(body, signal)) {
      const d = chunk.choices?.[0]?.delta;
      if (d?.content) content += d.content;
      if (d?.reasoning_content) reasoning += d.reasoning_content;
    }
    return { content, reasoning };
  }

  /** Token count of a text with the loaded model's tokenizer. */
  async countTokens(text: string): Promise<number> {
    try {
      const r = await fetch(`${this.baseURL}/tokenize`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ content: text }) });
      const j: any = await r.json();
      return Array.isArray(j.tokens) ? j.tokens.length : Math.ceil(text.length / 3);
    } catch { return Math.ceil(text.length / 3); }
  }
}
