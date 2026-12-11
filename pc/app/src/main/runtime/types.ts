// The local AI runtime as the rest of the app sees it: the language model server, the speech
// recogniser, and what is installed. Implemented by the model manager (runtime/ModelManager.ts),
// which downloads, starts, fits and restarts them.
import type { LlamaServer } from '../llm/LlamaServer';
import type { WhisperServer } from '../voice/WhisperServer';

export interface LocalRuntime {
  readonly llama: LlamaServer;
  readonly whisper: WhisperServer;
  /** The language model in use ("Qwen3.5-9B Q4_K_S"), or null when none is installed. */
  readonly llmModel: string | null;
  /** The speech recognition model ("whisper large-v3-turbo q5_0"), or null when none is installed. */
  readonly recogniserModel: string | null;
  /** Where llama.cpp runs: "CUDA 12", "Vulkan" or "CPU". */
  readonly backend: string;
  /** Engines passed over in this session because they failed on this PC (binary → why). */
  readonly engineFailures?: ReadonlyMap<string, string>;
  /** The folder holding the runtimes and models (for the free-space check). */
  readonly modelsDirectory: string;
  /** Start a server again that stopped or failed; true once it is running again. */
  restart(which: 'llama' | 'whisper'): Promise<boolean>;
}
