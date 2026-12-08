// How hard Kyora may work on this PC. The iPad's budgets were sized for Apple Intelligence (a 4K
// context window) and an iPad's battery: a thalamic context budget of 900 tokens (1,600 with files),
// a neural lattice ticking every 250 ms with at most 60,000 events while the brain panel shows
// (4,000 otherwise) and 48 synapses per spike, and fixed generation deadlines (45 s with tools,
// 25 s without). On the laptop (RTX 4060 Laptop, Ryzen 7, 18 GB) the same rules run with budgets
// raised to what it sustains:
// - the context budget follows the loaded model's window (16K → 4,000 / 6,400 tokens with files;
//   32K → 8,000 / 12,800), and the files sent with a message get the same proportion of it;
// - on mains power the lattice ticks at 10 Hz with an adaptive panel cap (as many events as finish
//   within 45 ms of each tick, never fewer than the original 60,000), 40,000 events between panel
//   views and 64 synapses per spike (the Core default); on battery, while a full-screen app runs or
//   while a video renders, the original values apply;
// - deadlines stretch to the measured speed of this PC (never shorter than the original);
// - the coding and design budgets grow with the window (excerpts, plans, benchmark answers).
// What Kyora decides is unchanged: the hypothalamus still regulates against battery and heat, the
// cerebellum still sets the reply length (120 + 600 × verbosity, at most 900 / 400 tokens).
import type { BodyState } from '../core/CoreAPI';
import type { LanguageEngine } from '../llm/types';
import type { LlamaServer } from '../llm/LlamaServer';
import { DeviceState } from './DeviceState';

/** The lattice loop's settings in kyora-core (LatticeLoop.Mode in the bridge). */
export interface LatticeMode {
  periodMs: number;
  panelVisible: boolean;
  paused: boolean;
  panelCap: number;
  idleCap: number;
  synapsesPerSpike: number;
  adaptiveTargetMs: number;
  body: BodyState;
}

/** The iPad's lattice settings (JarvisController's lattice loop). */
export const ORIGINAL_LATTICE = { periodMs: 250, panelCap: 60_000, idleCap: 4_000, synapsesPerSpike: 48, adaptiveTargetMs: 0 } as const;
/** On mains power. */
export const MAINS_LATTICE = { periodMs: 100, panelCap: 60_000, idleCap: 40_000, synapsesPerSpike: 64, adaptiveTargetMs: 45 } as const;

/** The original thalamic budgets (Orchestrator: `files.isEmpty ? 900 : 1600`). */
const ORIGINAL_BUDGET = { plain: 900, files: 1600 };
/** The original attachment excerpt (ContextBuilder: 2,400 characters shared by the files of a message, 600 for earlier files). */
const ORIGINAL_ATTACHMENT_CHARS = { current: 2400, recent: 600 };

/** Tokens around the reply that the original did not count: the JSON structure (field names,
 *  explanations, options) and, with tools, up to three short tool-call rounds. */
const STRUCTURE_TOKENS = 160;
const TOOL_ROUND_TOKENS = 3 * 120;
/** Persona instructions and the eight tool descriptions, in prompt tokens. */
const PERSONA_TOKENS = 700;
const TOOL_SPEC_TOKENS = 1000;
/** Tools themselves (a web page loads for up to 15 s) once generation alone needs the original deadline. */
const TOOL_SECONDS = 20;

export class PerformanceProfile {
  /** Engines that generate on the local llama-server, and whether they think first (Deep Think). */
  private readonly serverEngines = new Map<LanguageEngine, { thinking: boolean }>();
  /** A full-screen app (a game, a film) is in front: Kyora keeps to the original budgets. */
  fullscreenApp = false;
  /** Something heavy runs on this PC for Kyora (a video render, an image generation). */
  heavyWork?: () => boolean;

  constructor(private readonly server: LlamaServer) {}

  /** Register an engine that runs on the local server (`thinking`: Deep Think). */
  useServer(engine: LanguageEngine, thinking = false) { this.serverEngines.set(engine, { thinking }); }

  /** The loaded model's context window in tokens (0 when no model is loaded). */
  get contextWindow(): number { return this.server.currentConfig?.contextSize ?? 0; }

  /** On mains power with nothing in front that needs the machine more. */
  get unconstrained(): boolean {
    return DeviceState.onAC && !DeviceState.body().lowPowerMode && !this.fullscreenApp && !(this.heavyWork?.() ?? false);
  }

  /** How many times the original context fits (1 with a 4K window or no model, 4 at 16K, 8 at 32K). */
  private get contextScale(): number {
    const n = this.contextWindow;
    if (n >= 32_768) return 8;
    if (n >= 16_384) return 4;
    return 1;
  }

  /** Thalamic context budget (BrainInput.tokenBudget). */
  tokenBudget(withFiles: boolean): number {
    const s = this.contextScale;
    if (s === 1) return withFiles ? ORIGINAL_BUDGET.files : ORIGINAL_BUDGET.plain;
    return withFiles ? 1600 * s : 1000 * s;
  }

  /** Characters of file text shared by the files of the current message, and for earlier files. */
  attachmentChars(current: boolean): number {
    const s = this.contextScale;
    return (current ? ORIGINAL_ATTACHMENT_CHARS.current : ORIGINAL_ATTACHMENT_CHARS.recent) * s;
  }

  /** Thinking tokens Deep Think may spend before answering (mains 2,048 · battery 512). */
  thinkingBudget(): number { return DeviceState.onAC && !DeviceState.body().lowPowerMode ? 2048 : 512; }

  /**
   * Seconds a generation may take before the turn gives up on it: the original deadline (`base`),
   * or longer when this PC needs longer for `maxTokens` at its measured speed.
   */
  deadline(engine: LanguageEngine, base: number, maxTokens: number, withTools: boolean): number {
    const local = this.serverEngines.get(engine);
    if (!local) return base;
    const tokens = maxTokens + STRUCTURE_TOKENS + (withTools ? TOOL_ROUND_TOKENS : 0) + (local.thinking ? this.thinkingBudget() : 0);
    const prompt = PERSONA_TOKENS + (withTools ? TOOL_SPEC_TOKENS : 0) + this.tokenBudget(false);
    const generation = this.server.deadline(0, tokens, prompt);
    return Math.max(base, generation + (withTools ? TOOL_SECONDS : 0));
  }

  /** The lattice loop's mode for the current state of the HUD and the device. */
  latticeMode(panelVisible: boolean, paused: boolean, body: BodyState): LatticeMode {
    const v = this.unconstrained ? MAINS_LATTICE : ORIGINAL_LATTICE;
    return { ...v, panelVisible, paused, body };
  }

  // Coding and design (the studio's agent, the coding benchmark, the 3D designer) ----------------

  /** File excerpt the coding agent shows the model (original 4,000 characters; halved when over, as before). */
  get codeExcerptChars(): number { return this.contextScale >= 4 ? 24_000 : 4000; }
  /** GeneratedCodePlan / GeneratedCodeEdit (original 1,600 tokens). */
  get codePlanTokens(): number { return this.contextScale >= 4 ? 4096 : 1600; }
  /** A coding-benchmark answer (original 1,200 tokens). */
  get benchAnswerTokens(): number { return this.contextScale >= 4 ? 2048 : 1200; }
  /** GeneratedModelSpec for the 3D designer (2,400 tokens, as in the original). */
  readonly designTokens = 2400;
}
