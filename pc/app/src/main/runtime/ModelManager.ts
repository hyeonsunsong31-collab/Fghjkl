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
import { LlamaServer, type LlamaConfig } from '../llm/LlamaServer';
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

  /** What is installed, as configurations (null where the server or its model is missing). */
  async discover(): Promise<{ llama: LlamaConfig | null; whisper: WhisperConfig | null }> {
    const nvidia = await hasNvidiaGPU();
    const backends: [string, string][] = nvidia ? [['cuda12', 'CUDA 12'], ['vulkan', 'Vulkan'], ['cpu', 'CPU']] : [['vulkan', 'Vulkan'], ['cpu', 'CPU']];
    let llama: LlamaConfig | null = null;
    const llamaBackend = backends.find(([dir]) => exists(path.join(binDir, 'llama', dir, `llama-server${exe}`)));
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
    const whisperBackend = (usable.length ? usable : whisperBackends).find(([dir]) => exists(path.join(binDir, 'whisper', dir, `whisper-server${exe}`)));
    const speechModel = files(path.join(modelsDir, 'whisper'), /^ggml-.*\.bin$/i).filter((f) => !/silero/i.test(path.basename(f)))[0];
    if (whisperBackend && speechModel) {
      const [dir, gpu] = whisperBackend;
      // A CUDA build without the CUDA libraries beside it finds them in llama.cpp's CUDA folder.
      const cudaLibs = path.join(binDir, 'llama', 'cuda12');
      const extraPath = gpu && !files(path.join(binDir, 'whisper', dir), /^cublas64_\d+\.dll$/i).length && files(cudaLibs, /^cublas64_\d+\.dll$/i).length ? [cudaLibs] : undefined;
      whisper = {
        extraPath,
        binary: path.join(binDir, 'whisper', dir, `whisper-server${exe}`),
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

  /** An engine folder is about to be replaced: stop the server that runs from it. */
  async release(dir: string): Promise<void> {
    const inside = (file?: string) => !!file && path.resolve(file).toLowerCase().startsWith(path.resolve(dir).toLowerCase() + path.sep);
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
    const found = await this.discover();
    if (!found.whisper) return false;
    this.whisperConfig = found.whisper;
    this.recogniserModel = path.basename(found.whisper.model);
    return this.restart('whisper');
  }

  async stop() {
    await Promise.all([this.llama.stop(), this.whisper.stop()]);
  }
}
