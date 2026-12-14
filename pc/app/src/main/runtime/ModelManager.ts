// The local AI runtime: finds the installed servers and models, chooses the backend this PC runs
// best (CUDA 12 on an NVIDIA GPU, else Vulkan, else the CPU), starts llama-server (the language
// model, in place of Apple Intelligence) and whisper-server (speech recognition, in place of Apple's
// recognisers), and restarts them on request (the self-check) or when the recogniser keeps failing.
//
// Layout under the program folder (written by the installer and the first-boot download):
//   bin\llama\<cuda12|vulkan|cpu>\llama-server.exe      bin\whisper\<cuda|cpu>\whisper-server.exe
//   models\llm\*.gguf (+ mmproj-*.gguf)                  models\llm-eco\*.gguf (battery profile)
//   models\whisper\ggml-*.bin (+ ggml-silero-*.bin, whisper's speech check)
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFile } from 'node:child_process';
import { LlamaServer, type Device, type LlamaConfig } from '../llm/LlamaServer';
import { WhisperServer, type WhisperConfig } from '../voice/WhisperServer';
import { binDir, modelsDir } from '../paths';
import { Defaults } from '../support/Defaults';
import { Log } from '../support/log';
import type { LocalRuntime } from './types';

const exe = process.platform === 'win32' ? '.exe' : '';

/** The context window loaded by default (the performance profile scales the budgets with it). */
export const DEFAULT_CONTEXT = 16_384;

function exists(file: string): boolean {
  try { return fs.statSync(file).isFile(); } catch { return false; }
}

function files(dir: string, pattern: RegExp): string[] {
  try {
    return fs.readdirSync(dir).filter((n) => pattern.test(n)).map((n) => path.join(dir, n))
      .filter(exists).sort((a, b) => fs.statSync(b).size - fs.statSync(a).size);
  } catch { return []; }
}

/** An NVIDIA GPU with a working driver answers nvidia-smi. */
export function hasNvidiaGPU(): Promise<boolean> {
  return new Promise((resolve) => {
    execFile('nvidia-smi', ['-L'], { timeout: 5000, windowsHide: true }, (err, stdout) => resolve(!err && /GPU \d/.test(stdout)));
  });
}

/** Physical cores to give a server (leave room for the HUD, the core and the other server). */
function threads(): number {
  const logical = os.availableParallelism?.() ?? os.cpus().length;
  return Math.max(2, Math.min(8, Math.floor(logical / 2)));
}

export class ModelManager implements LocalRuntime {
  readonly llama = new LlamaServer();
  readonly whisper = new WhisperServer();
  llmModel: string | null = null;
  recogniserModel: string | null = null;
  backend = 'CPU';
  readonly modelsDirectory = modelsDir;
  private llamaConfig?: LlamaConfig;
  private whisperConfig?: WhisperConfig;
  private started = false;
  /** Engines that failed on this PC in this session (binary → why): discover() passes over them.
   *  Each start of Kyora tries the best engine again (a driver update may have fixed it). */
  private readonly failedEngines = new Map<string, string>();
  /** The devices each llama.cpp GPU build sees (its --list-devices), asked once per session. */
  private readonly deviceLists = new Map<string, Promise<Device[] | null>>();

  constructor() {
    this.llama.on('gave-up', (why: string, binary: string) => this.nextEngine('llama', why, binary));
    this.whisper.on('gave-up', (why: string, binary: string) => this.nextEngine('whisper', why, binary));
  }

  /** Why an engine was passed over in this session, by binary (the self-check reports it). */
  get engineFailures(): ReadonlyMap<string, string> { return this.failedEngines; }

  /** What is installed, as configurations (null where the server or its model is missing). */
  async discover(): Promise<{ llama: LlamaConfig | null; whisper: WhisperConfig | null }> {
    const nvidia = await hasNvidiaGPU();
    const backends: [string, string][] = nvidia ? [['cuda12', 'CUDA 12'], ['vulkan', 'Vulkan'], ['cpu', 'CPU']] : [['vulkan', 'Vulkan'], ['cpu', 'CPU']];
    let llama: LlamaConfig | null = null;
    let llamaBackend: [string, string] | undefined;
    for (const backend of backends) {
      const binary = path.join(binDir, 'llama', backend[0], `llama-server${exe}`);
      if (!exists(binary) || this.failedEngines.has(binary)) continue;
      if (backend[0] !== 'cpu' && !(await this.seesGPU(binary, backend))) continue;
      llamaBackend = backend;
      break;
    }
    const eco = Defaults.bool('KyoraEcoModel');
    const models = files(path.join(modelsDir, eco ? 'llm-eco' : 'llm'), /\.gguf$/i).filter((f) => !/mmproj/i.test(path.basename(f)));
    const model = models[0] ?? files(path.join(modelsDir, eco ? 'llm' : 'llm-eco'), /\.gguf$/i).filter((f) => !/mmproj/i.test(path.basename(f)))[0];
    if (llamaBackend && model) {
      const [dir, name] = llamaBackend;
      const gpu = dir !== 'cpu';
      const mmproj = files(path.dirname(model), /^mmproj.*\.gguf$/i)[0];
      llama = {
        binary: path.join(binDir, 'llama', dir, `llama-server${exe}`),
        model,
        mmproj,
        mmprojOnCpu: true,
        contextSize: DEFAULT_CONTEXT,
        gpuLayers: gpu ? 99 : 0,
        fit: gpu,
        fitMarginMiB: 768,
        flashAttention: gpu,
        kvQuant: 'q8_0',
        threads: threads(),
        parallel: 1,
        label: `${path.basename(model, '.gguf')} · ${name}`,
      };
    }
    let whisper: WhisperConfig | null = null;
    const whisperBackends: [string, boolean][] = nvidia ? [['cuda', true], ['cpu', false]] : [['cpu', false]];
    const engine = Defaults.string('JarvisRecogniser') ?? 'auto';
    const usable = whisperBackends.filter(([, gpu]) => engine === 'auto' || (engine === 'gpu') === gpu);
    const whisperBinary = (dir: string) => path.join(binDir, 'whisper', dir, `whisper-server${exe}`);
    const runnable = (list: [string, boolean][]) => list.filter(([dir]) => exists(whisperBinary(dir)) && !this.failedEngines.has(whisperBinary(dir)));
    const whisperBackend = (runnable(usable).length ? runnable(usable) : runnable(whisperBackends))[0];
    const speechModel = files(path.join(modelsDir, 'whisper'), /^ggml-.*\.bin$/i).filter((f) => !/silero/i.test(path.basename(f)))[0];
    if (whisperBackend && speechModel) {
      const [dir, gpu] = whisperBackend;
      // A CUDA build without the CUDA libraries beside it finds them in llama.cpp's CUDA folder.
      const cudaLibs = path.join(binDir, 'llama', 'cuda12');
      const extraPath = gpu && !files(path.join(binDir, 'whisper', dir), /^cublas64_\d+\.dll$/i).length && files(cudaLibs, /^cublas64_\d+\.dll$/i).length ? [cudaLibs] : undefined;
      whisper = {
        extraPath,
        binary: whisperBinary(dir),
        model: speechModel,
        vadModel: files(path.join(modelsDir, 'whisper'), /^ggml-silero.*\.bin$/i)[0],
        threads: threads(),
        gpu,
        flashAttention: gpu,
        label: `${path.basename(speechModel, '.bin').replace(/^ggml-/, '')} · ${gpu ? 'GPU' : 'CPU'}`,
      };
    }
    this.backend = llama ? llamaBackend![1] : nvidia ? 'CUDA 12' : 'CPU';
    return { llama, whisper };
  }

  /** A llama.cpp GPU build that lists no GPU of its kind (CUDA without a working NVIDIA driver,
   *  Vulkan without a Vulkan driver) would quietly run on the CPU: the next engine is tried instead. */
  private async seesGPU(binary: string, [dir, name]: [string, string]): Promise<boolean> {
    let list = this.deviceLists.get(binary);
    if (!list) { list = LlamaServer.listDevices(binary); this.deviceLists.set(binary, list); }
    const devices = await list;
    if (!devices) return true; // this build can't say: it is tried
    const kind = dir === 'vulkan' ? /^Vulkan\d/i : /^CUDA\d/i;
    const gpu = devices.find((d) => kind.test(d.name));
    if (gpu) return true;
    const why = `its ${name} build finds no GPU (${devices.map((d) => d.name).join(', ') || 'no devices'})`;
    this.failedEngines.set(binary, why);
    Log.llm.warn(`llama.cpp: ${why}; trying the next engine`);
    return false;
  }

  /** An engine keeps failing on this PC: continue on the next one (llama.cpp CUDA 12 → Vulkan → CPU,
   *  whisper GPU → CPU) for the rest of this session. Runs between reloads, never beside one. */
  private nextEngine(which: 'llama' | 'whisper', why: string, binary: string) {
    this.reloading = (this.reloading ?? Promise.resolve()).then(() => this.nextEngineNow(which, why, binary))
      .catch((e) => (which === 'llama' ? Log.llm : Log.voice).error(`Engine switch: ${e?.message ?? e}`));
  }

  private async nextEngineNow(which: 'llama' | 'whisper', why: string, binary: string) {
    const server = which === 'llama' ? this.llama : this.whisper;
    const log = which === 'llama' ? Log.llm : Log.voice;
    const name = which === 'llama' ? 'llama-server' : 'whisper-server';
    const current = server.currentConfig;
    // Something else moved the server on meanwhile (a reload, the input check's switch).
    if (!current || current.binary !== binary) return;
    this.failedEngines.set(binary, why);
    const found = await this.discover();
    if (which === 'llama') {
      const next = found.llama;
      if (!next || next.binary === binary) { log.error(`${name} (${current.label}): ${why}, and there is no other engine to try`); server.retrying = false; return; }
      log.warn(`${name} (${current.label}): ${why} — continuing with ${next.label}`);
      await this.llama.stop();
      this.llamaConfig = next;
      this.llmModel = path.basename(next.model);
      void this.llama.start(next).catch((e) => log.error(`${name}: ${e?.message ?? e}`));
    } else {
      const next = found.whisper;
      if (!next || next.binary === binary) { log.error(`${name} (${current.label}): ${why}, and there is no other engine to try`); server.retrying = false; return; }
      log.warn(`${name} (${current.label}): ${why} — continuing with ${next.label}`);
      await this.whisper.stop();
      this.whisperConfig = next;
      this.recogniserModel = path.basename(next.model);
      void this.whisper.start(next).catch((e) => log.error(`${name}: ${e?.message ?? e}`));
    }
  }

  /** Start both servers with what is installed (each in the background; failures are reported by status). */
  async start() {
    if (this.started) return;
    this.started = true;
    const found = await this.discover();
    this.llamaConfig = found.llama ?? undefined;
    this.whisperConfig = found.whisper ?? undefined;
    this.llmModel = found.llama ? path.basename(found.llama.model) : null;
    this.recogniserModel = found.whisper ? path.basename(found.whisper.model) : null;
    Log.llm.info(`Local runtime: language model ${this.llmModel ?? 'not installed'}, recogniser ${this.recogniserModel ?? 'not installed'}, backend ${this.backend}`);
    // The recogniser first: listening is what the user notices first.
    if (this.whisperConfig) void this.whisper.start(this.whisperConfig).catch((e) => Log.voice.error(`whisper-server: ${e?.message ?? e}`));
    else this.whisper.noteNotInstalled();
    if (this.llamaConfig) void this.llama.start(this.llamaConfig).catch((e) => Log.llm.error(`llama-server: ${e?.message ?? e}`));
  }

  /** Files arrived (the first-boot download): start what can start now, and move to a better model
   *  when one came in (the 9B after the 4B, the vision projector). The language model is only
   *  restarted between turns: `idle` says when. */
  async reload(idle: () => boolean = () => true): Promise<void> {
    this.reloading = (this.reloading ?? Promise.resolve()).then(() => this.reloadNow(idle)).catch((e) => Log.llm.error(`Runtime reload: ${e?.message ?? e}`));
    return this.reloading;
  }
  private reloading?: Promise<void>;
  private reloadTimer?: NodeJS.Timeout;

  private async reloadNow(idle: () => boolean) {
    clearTimeout(this.reloadTimer);
    this.started = true;
    const found = await this.discover();
    const w = found.whisper;
    if (w && !(this.whisperConfig && w.binary === this.whisperConfig.binary && w.model === this.whisperConfig.model && w.vadModel === this.whisperConfig.vadModel)) {
      await this.whisper.stop();
      this.whisperConfig = w;
      this.recogniserModel = path.basename(w.model);
      Log.voice.info(`Local runtime: speech recogniser now ${w.label}`);
      void this.whisper.start(w).catch((e) => Log.voice.error(`whisper-server: ${e?.message ?? e}`));
    }
    const l = found.llama;
    if (l && !(this.llamaConfig && l.binary === this.llamaConfig.binary && l.model === this.llamaConfig.model && l.mmproj === this.llamaConfig.mmproj)) {
      if (this.llama.ready && !idle()) {
        // Mid-turn: try again shortly.
        this.reloadTimer = setTimeout(() => { void this.reload(idle); }, 15_000);
        return;
      }
      await this.llama.stop();
      this.llamaConfig = l;
      this.llmModel = path.basename(l.model);
      Log.llm.info(`Local runtime: language model now ${l.label}`);
      void this.llama.start(l).catch((e) => Log.llm.error(`llama-server: ${e?.message ?? e}`));
    }
  }

  /** An engine folder is about to be replaced: stop the server that runs from it (the new files get
   *  a fresh chance: what failed or was seen from the old ones is forgotten). */
  async release(dir: string): Promise<void> {
    const inside = (file?: string) => !!file && path.resolve(file).toLowerCase().startsWith(path.resolve(dir).toLowerCase() + path.sep);
    for (const binary of [...this.failedEngines.keys()]) if (inside(binary)) this.failedEngines.delete(binary);
    for (const binary of [...this.deviceLists.keys()]) if (inside(binary)) this.deviceLists.delete(binary);
    if (inside(this.llamaConfig?.binary)) { await this.llama.stop(); this.llamaConfig = undefined; }
    if (inside(this.whisperConfig?.binary)) { await this.whisper.stop(); this.whisperConfig = undefined; }
  }

  async restart(which: 'llama' | 'whisper'): Promise<boolean> {
    if (which === 'llama') {
      if (!this.llamaConfig) return false;
      await this.llama.stop();
      try { await this.llama.start(this.llamaConfig); } catch (e: any) { Log.llm.error(`llama-server restart: ${e?.message ?? e}`); }
      return this.llama.ready;
    }
    if (!this.whisperConfig) return false;
    await this.whisper.stop();
    try { await this.whisper.start(this.whisperConfig); } catch (e: any) { Log.voice.error(`whisper-server restart: ${e?.message ?? e}`); }
    return this.whisper.ready;
  }

  /** The recogniser keeps failing on the GPU: continue on the CPU build (the input check's switch too). */
  async useRecogniserOn(device: 'gpu' | 'cpu'): Promise<boolean> {
    Defaults.set('JarvisRecogniser', device);
    // Asked for by name: the GPU build gets another chance even if it failed earlier in this session.
    if (device === 'gpu') for (const binary of [...this.failedEngines.keys()]) if (binary.startsWith(path.join(binDir, 'whisper'))) this.failedEngines.delete(binary);
    const found = await this.discover();
    if (!found.whisper) return false;
    this.whisperConfig = found.whisper;
    this.recogniserModel = path.basename(found.whisper.model);
    return this.restart('whisper');
  }

  /**
   * The language model steps aside for a while, its graphics memory given to another model (the video
   * studio's pictures); the function returned brings it back. Nothing changes when it runs on the CPU
   * or is not running.
   */
  async yieldGPU(): Promise<() => Promise<void>> {
    const config = this.llamaConfig;
    if (!config || !this.llama.ready || this.backend === 'CPU') return async () => {};
    await this.llama.stop();
    Log.llm.info('Local runtime: the language model steps aside for the picture model');
    return async () => {
      if (this.llama.ready || this.llamaConfig !== config) return;
      Log.llm.info('Local runtime: the language model comes back');
      await this.llama.start(config).catch((e) => Log.llm.error(`llama-server: ${e?.message ?? e}`));
    };
  }

  async stop() {
    await Promise.all([this.llama.stop(), this.whisper.stop()]);
  }
}
