// Silero VAD (snakers4/silero-vad v5, MIT, the ONNX build onnx-community published): a small neural
// network that tells speech from every other sound, 32 ms at a time.
//
// On the iPad, Apple's recognisers listened to everything and the energy detector only found the end
// of what they heard. On the PC nothing reaches whisper unless a detector hears speech begin, and a
// level detector needs speech 11 dB above the room: quiet speech, speech from across the room and
// speech over a gaming laptop's fans never got through (and the fans themselves held it "in speech"
// for 15 s at a time). This network hears all of those and ignores the fans, so it decides where
// speech begins and ends whenever its model is installed; the energy detector stays as the fallback.
//
// onnxruntime-node runs the network on its own thread (the call returns at once), 0.15 ms a window:
// no utility process is needed for it.
import type { InferenceSession, Tensor } from 'onnxruntime-node';
import fs from 'node:fs';

/** Samples one inference looks at (16 kHz), and the previous samples the v5 model takes in front. */
export const SILERO_WINDOW = 512;
export const SILERO_CONTEXT = 64;

/** The network's speech probability for successive 32 ms windows of a 16 kHz stream. */
export class SileroVAD {
  private constructor(
    private readonly ort: typeof import('onnxruntime-node'),
    private readonly session: InferenceSession,
    readonly modelPath: string,
  ) {
    this.sr = new ort.Tensor('int64', BigInt64Array.from([16_000n]), []);
    this.state = this.zeroState();
  }

  private readonly sr: Tensor;
  private state: Tensor;
  private context = new Float32Array(SILERO_CONTEXT);
  /** Samples waiting for a full window. */
  private pending = new Float32Array(0);
  /** The probability of the last window run. */
  last = 0;
  windows = 0;

  /** Loads the model; null when it is missing or onnxruntime cannot run it (`why` says which). */
  static async open(modelPath: string, why?: (reason: string) => void): Promise<SileroVAD | null> {
    if (!fs.existsSync(modelPath)) { why?.('model not installed'); return null; }
    try {
      const ort = await import('onnxruntime-node');
      // One thread, no memory arena: a 2 MB network needs neither (and Electron refuses the arena's
      // large blocks, as SD-Turbo found).
      const session = await ort.InferenceSession.create(modelPath, {
        executionProviders: ['cpu'], intraOpNumThreads: 1, interOpNumThreads: 1, enableCpuMemArena: false, graphOptimizationLevel: 'all',
      });
      if (!session.inputNames.includes('input') || !session.inputNames.includes('state') || !session.outputNames.includes('stateN')) {
        why?.(`unexpected model (inputs ${session.inputNames.join(', ')})`);
        return null;
      }
      const vad = new SileroVAD(ort, session, modelPath);
      // One window of silence: loads the kernels, and proves the model answers.
      await vad.process(new Float32Array(SILERO_WINDOW));
      vad.reset();
      return vad;
    } catch (e: any) {
      why?.(String(e?.message ?? e).slice(0, 200));
      return null;
    }
  }

  private zeroState(): Tensor { return new this.ort.Tensor('float32', new Float32Array(2 * 128), [2, 1, 128]); }

  /** Forget the stream so far (a new microphone, a restart). */
  reset() {
    this.state = this.zeroState();
    this.context = new Float32Array(SILERO_CONTEXT);
    this.pending = new Float32Array(0);
    this.last = 0;
  }

  /** The highest speech probability among the windows these samples complete (with the samples
   *  earlier calls left over); the last window's when they complete none. Calls must not overlap. */
  async process(samples: Float32Array): Promise<number> {
    let buffer = samples;
    if (this.pending.length) {
      buffer = new Float32Array(this.pending.length + samples.length);
      buffer.set(this.pending);
      buffer.set(samples, this.pending.length);
    }
    let best = -1;
    let offset = 0;
    for (; offset + SILERO_WINDOW <= buffer.length; offset += SILERO_WINDOW) {
      const input = new Float32Array(SILERO_CONTEXT + SILERO_WINDOW);
      input.set(this.context);
      input.set(buffer.subarray(offset, offset + SILERO_WINDOW), SILERO_CONTEXT);
      const out = await this.session.run({ input: new this.ort.Tensor('float32', input, [1, input.length]), state: this.state, sr: this.sr });
      this.state = out.stateN as Tensor;
      this.context = input.slice(input.length - SILERO_CONTEXT);
      const p = Number((out.output as Tensor).data[0]);
      this.last = Number.isFinite(p) ? p : 0;
      this.windows += 1;
      if (this.last > best) best = this.last;
    }
    this.pending = buffer.slice(offset);
    return best < 0 ? this.last : best;
  }
}

/**
 * Speech onsets and ends from the network's probabilities, one 100 ms block at a time, with the
 * energy detector's timing (VoiceActivityDetector): its hangover before speech counts as over and
 * its 15 s limit for sound that never pauses. A block is speech when one of its windows is at least
 * 0.5 (0.35 once speech has begun: Silero's own hysteresis), and two such blocks in a row begin it.
 */
export class NeuralSpeechDetector {
  startThreshold = 0.5;
  endThreshold = 0.35;
  startBlocks = 2;
  hangover = 0.85;
  maxSpeech = 15;

  isSpeaking = false;
  private run = 0;
  private silence = 0;
  private speechTime = 0;

  reset() {
    this.isSpeaking = false;
    this.run = 0;
    this.silence = 0;
    this.speechTime = 0;
  }

  process(probability: number, duration: number): { kind: 'speechStarted' } | { kind: 'speechEnded'; duration: number } | null {
    if (!this.isSpeaking) {
      if (probability >= this.startThreshold) {
        this.run += 1;
        if (this.run >= this.startBlocks) {
          this.isSpeaking = true;
          this.silence = 0;
          this.speechTime = this.run * duration;
          return { kind: 'speechStarted' };
        }
      } else {
        this.run = 0;
      }
      return null;
    }
    this.speechTime += duration;
    if (this.speechTime >= this.maxSpeech) {
      const d = this.speechTime;
      this.reset();
      return { kind: 'speechEnded', duration: d };
    }
    if (probability >= this.endThreshold) {
      this.silence = 0;
    } else {
      this.silence += duration;
      if (this.silence >= this.hangover) {
        const d = this.speechTime - this.silence;
        this.isSpeaking = false;
        this.run = 0;
        this.silence = 0;
        return { kind: 'speechEnded', duration: Math.max(0, d) };
      }
    }
    return null;
  }
}
