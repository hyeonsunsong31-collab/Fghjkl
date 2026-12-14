// Speech recognition for Korean and English (Voice/SpeechInputService.swift), on the PC with
// whisper.cpp in place of Apple's two recognisers.
//
// What stays exactly as on the iPad: the listening modes (wake-only / conversation), the energy VAD
// and its thresholds (100 ms blocks, like iOS's microphone tap), the 0.6 s look-back at speech
// onset, the endpoints (VAD end of speech > 0.25 s, words unchanged for 1.8 s, 1.4 s to finalise,
// a named command stable for 1.3 s, push-to-talk delivered 450 ms after release), the choice
// between the Korean and English hypotheses (bestHypothesis), the voice measurement of every
// utterance, the start retries, the watchdog and every message.
//
// What whisper changes: it does not stream, so an utterance's audio is kept from its onset and
// transcribed again as it grows (the partial results, every ~0.5 s of new audio), and once more
// when it ends (the final result). "Both recognisers hear the same audio" becomes: whisper detects
// the language, and when it is not sure (or hears neither Korean nor English) the utterance is
// transcribed in both languages and the more confident hypothesis wins, as before.
import type { DetectedLanguage, LanguageMode, VoiceState } from '../../shared/types';
import type { CoreAPI, VoiceFeatures, WakeMatch } from '../core/CoreAPI';
import { VoiceActivityDetector, hangulRatio, type VADEvent } from './VoiceActivityDetector';
import { NeuralSpeechDetector, type SileroVAD } from './SileroVAD';
import { isJustTheName } from './AssistantName';
import type { WhisperResult, WhisperServer } from './WhisperServer';
import { Defaults } from '../support/Defaults';
import { CrashLog } from '../support/CrashLog';
import { Log } from '../support/log';

export type ListeningMode = 'wakeOnly' | 'conversation';

export interface Hypothesis {
  text: string;
  confidence: number;
  isFinal: boolean;
}

/** Why the microphone could not start. */
export class MicrophoneError extends Error {
  constructor(message: string, readonly kind: 'denied' | 'noDevice' | 'other') { super(message); }
}

/**
 * The microphone (captured in the audio renderer with getUserMedia and an AudioWorklet): 16 kHz mono
 * float blocks of 100 ms. Echo cancellation is the getUserMedia constraint (off by default, as the
 * iPad's voice processing).
 */
export interface MicrophoneSource {
  start(options: { echoCancellation: boolean }): Promise<void>;
  restart(options: { echoCancellation: boolean }): Promise<void>;
  stop(): void;
  readonly isCapturing: boolean;
  /** Echo cancellation is applied to the running capture. */
  readonly echoCancellation: boolean;
  /** Something is playing through the speakers (Kyora's voice, music). */
  readonly isPlaying: boolean;
  onBlock?: (samples: Float32Array) => void;
}

export const SAMPLE_RATE = 16_000;
/** The look-back at speech onset: the detector needs a few blocks to be sure. */
const ONSET_LOOKBACK = 0.6;
/** Microphone audio kept for utterances (push-to-talk can be long). */
const RING_SECONDS = 60;
/** Whisper's window; longer audio is transcribed in parts. */
const WINDOW_SECONDS = 28;

interface Health {
  sinceLastBuffer: number;
  sinceLastSound: number;
  /** Seconds since a sample was not zero (a restart does not count as sound). */
  sinceRealSound: number;
  buffers: number;
  speaking: boolean;
}

/**
 * Between the microphone and the recogniser (AudioRouter): level meter, VAD, the last minute of
 * audio, the voice of each utterance once it ends, and simple health figures for the watchdog.
 */
class AudioRouter {
  /** The original's energy detector: always fed (the level meter, its noise floor), and the one that
   *  decides when the network is not there. */
  readonly vad = new VoiceActivityDetector();
  /** Onsets and ends from the network's probabilities, when its model is loaded (PC). */
  readonly neural = new NeuralSpeechDetector();
  private silero: SileroVAD | null = null;
  /** Which detector decides: the network takes over as soon as it answers; the energy detector
   *  comes back (the network failed) only between utterances. */
  private usingNeural = false;
  /** Blocks go through the network one after another, in order. */
  private chain: Promise<void> = Promise.resolve();
  private queued = 0;
  /** The network's highest probability lately (for the input check). */
  private recentProbability = 0;
  onNeuralFailure?: (reason: string) => void;
  private lastMeterTime = 0;
  private lastBufferTime = 0;
  private lastSoundTime = 0;
  private lastRealSound = -1;
  private buffers = 0;
  private readonly ring = new Float32Array(SAMPLE_RATE * RING_SECONDS);
  private ringWrite = 0;
  /** Samples received since the start (absolute positions index into the ring). */
  written = 0;
  /** Where the current speech (by the VAD) began, for the voice measurement. */
  speechStart: number | null = null;
  onVAD?: (event: VADEvent, onset: number) => void;
  onLevel?: (meter: number) => void;
  onSegment?: (samples: Float32Array) => void;

  private static now() { return performance.now() / 1000; }

  resetHealth() {
    const now = AudioRouter.now();
    this.lastBufferTime = now;
    this.lastSoundTime = now;
    this.buffers = 0;
  }

  health(): Health {
    const now = AudioRouter.now();
    return {
      sinceLastBuffer: now - this.lastBufferTime, sinceLastSound: now - this.lastSoundTime,
      sinceRealSound: this.lastRealSound < 0 ? Infinity : now - this.lastRealSound, buffers: this.buffers, speaking: this.isSpeaking,
    };
  }

  /** Someone is speaking, by the detector that decides. */
  get isSpeaking(): boolean { return this.usingNeural ? this.neural.isSpeaking : this.vad.isSpeaking; }

  /** The network that hears speech (null: the energy detector decides). */
  setNeural(vad: SileroVAD | null) { this.silero = vad; }
  get neuralLoaded(): boolean { return this.silero !== null; }

  /** The detector in use, for the input check. */
  get detectorSummary(): string {
    if (this.usingNeural) return `Silero network (speech ${this.recentProbability.toFixed(2)})`;
    const v = this.vad;
    const threshold = Math.max(v.minimumDB, v.noiseFloorDB + v.marginDB);
    return `energy (room ${v.noiseFloorDB.toFixed(0)} dB, speech above ${threshold.toFixed(0)} dB${this.silero ? ', network waiting for a pause' : ''})`;
  }

  handle(samples: Float32Array) {
    const n = samples.length;
    if (n === 0) return;
    const level = VoiceActivityDetector.level(samples);
    let peak = 0;
    for (let i = 0; i < n; i++) { const a = Math.abs(samples[i]); if (a > peak) peak = a; }
    const duration = n / SAMPLE_RATE;
    const now = AudioRouter.now();
    this.lastBufferTime = now;
    // Exact digital silence (all zeros) means the microphone path is broken, not a quiet room.
    if (peak > 0) { this.lastSoundTime = now; this.lastRealSound = now; }
    this.buffers += 1;
    this.record(samples);
    const end = this.written;
    const silero = this.silero;
    if (!silero && this.queued === 0) { this.decide(level, duration, end, null, now); return; }
    // The network's answer comes a fraction of a millisecond later; blocks are decided in order.
    this.queued += 1;
    this.chain = this.chain.then(async () => {
      let probability: number | null = null;
      if (silero && this.silero === silero) {
        try {
          // An answer that never comes (it takes a fraction of a millisecond) must not stop listening.
          let timer: NodeJS.Timeout | undefined;
          probability = await Promise.race([
            silero.process(samples),
            new Promise<never>((_, reject) => { timer = setTimeout(() => reject(new Error('no answer in 2 s')), 2000); }),
          ]).finally(() => clearTimeout(timer));
        } catch (e: any) {
          // A network that fails is not tried again this session: the energy detector takes over.
          if (this.silero === silero) {
            this.silero = null;
            this.onNeuralFailure?.(String(e?.message ?? e).slice(0, 160));
          }
        }
      }
      this.queued -= 1;
      this.decide(level, duration, end, probability, AudioRouter.now());
    });
  }

  /** One block's decision: speech starts, ends or goes on (`end`: where the block ends in the stream). */
  private decide(level: number, duration: number, end: number, probability: number | null, now: number) {
    // The energy detector follows the level whichever detector decides (the meter, its noise floor).
    const energyEvent = this.vad.process(level, duration);
    if (probability !== null) this.recentProbability = Math.max(probability, this.recentProbability * 0.9);
    let closing: VADEvent | null = null;
    if (probability !== null && !this.usingNeural) {
      // The network takes over at once (a laptop's fans can hold the energy detector "in speech" for
      // 15 s): speech the energy detector was following ends here, and the network finds the next.
      if (this.vad.isSpeaking && this.speechStart !== null) {
        closing = { kind: 'speechEnded', duration: Math.max(0, (end - this.speechStart) / SAMPLE_RATE - ONSET_LOOKBACK) };
      }
      this.usingNeural = true;
      this.neural.reset();
    } else if (probability === null && this.usingNeural && !this.neural.isSpeaking) {
      // The network is gone: back to the energy detector between utterances.
      this.usingNeural = false;
    }
    // The network gone mid-utterance: its silence ends the utterance as usual, then energy decides.
    const decided = this.usingNeural ? this.neural.process(probability ?? 0, duration) : energyEvent;
    const event = closing ?? decided;
    let segment: Float32Array | null = null;
    let onset = end;
    if (event) {
      if (event.kind === 'speechStarted') {
        // The detector needs a few blocks to be sure: start a little earlier.
        this.speechStart = Math.max(0, end - Math.round(ONSET_LOOKBACK * SAMPLE_RATE));
        onset = this.speechStart;
      } else {
        if (this.speechStart !== null) segment = this.recorded(this.speechStart, end, 8);
        this.speechStart = null;
      }
    }
    const meter = this.vad.meter;
    const sendMeter = now - this.lastMeterTime > 0.05;
    if (sendMeter) this.lastMeterTime = now;
    if (event) this.onVAD?.(event, onset);
    if (sendMeter) this.onLevel?.(meter);
    if (segment && segment.length > SAMPLE_RATE * 0.5) this.onSegment?.(segment);
  }

  private record(samples: Float32Array) {
    const capacity = this.ring.length;
    let offset = 0;
    while (offset < samples.length) {
      const count = Math.min(samples.length - offset, capacity - this.ringWrite);
      this.ring.set(samples.subarray(offset, offset + count), this.ringWrite);
      this.ringWrite = (this.ringWrite + count) % capacity;
      offset += count;
    }
    this.written += samples.length;
  }

  /** The samples between absolute positions `start` and `end`, at most `maxSeconds` (the latest). */
  recorded(start: number, end = this.written, maxSeconds = RING_SECONDS): Float32Array {
    const capacity = this.ring.length;
    const stop = Math.min(end, this.written);
    const available = Math.min(stop - start, capacity - (this.written - stop), Math.round(SAMPLE_RATE * maxSeconds));
    if (available <= 0) return new Float32Array(0);
    const out = new Float32Array(available);
    let read = (this.ringWrite - (this.written - stop) - available + capacity * 2) % capacity;
    let offset = 0;
    while (offset < available) {
      const count = Math.min(available - offset, capacity - read);
      out.set(this.ring.subarray(read, read + count), offset);
      read = (read + count) % capacity;
      offset += count;
    }
    return out;
  }
}

/** One utterance being recognised (the iPad's per-language recognition sessions, merged). */
interface Utterance {
  id: number;
  /** Absolute sample positions; `end` is set once the utterance is over. */
  start: number;
  end: number | null;
  began: number;
  pushToTalk: boolean;
  /** Audio length at the last partial transcription. */
  partialAt: number;
  /** The language partial results are transcribed in ('auto' until whisper is sure). */
  partialLanguage: string;
  hypotheses: Map<DetectedLanguage, Hypothesis>;
  finalRequested: boolean;
  finalDone: boolean;
}

/** Whisper's well-known inventions on noise and silence: never something said to Kyora. */
const HALLUCINATIONS: RegExp[] = [
  /^(시청|청취)해\s*주셔서\s*감사합니다/,
  /^구독(과|,)?\s*좋아요/,
  /^(자막|번역)\s*(제공|by)/,
  /^(MBC|KBS|SBS|YTN)\s*뉴스/,
  /^다음\s*(영상|시간)에\s*(만나요|뵙겠습니다)/,
  /^thanks?\s+(you\s+)?for\s+watching/i,
  /^please\s+(like\s+and\s+)?subscribe/i,
  /^(subtitles|captions|transcription)\s+by/i,
  /amara\.org/i,
];

/** The recognised text without whisper's annotations, no-speech segments and inventions. */
export function cleanTranscript(r: WhisperResult): string {
  const kept = r.segments.length ? r.segments.filter((s) => !(s.noSpeechProb > 0.6 && s.avgLogprob < -1)) : null;
  let text = kept ? kept.map((s) => s.text).join('') : r.text;
  text = text
    .replace(/\[[^\]]*\]/g, ' ')
    .replace(/\((?:[^)]*?)(음악|박수|웃음|기침|침묵|music|applause|laughter|laughs|silence|noise|inaudible)(?:[^)]*?)\)/gi, ' ')
    .replace(/[♪♫]+/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
  if (/^[\s\p{P}\p{S}]*$/u.test(text)) return '';
  if (HALLUCINATIONS.some((rx) => rx.test(text))) return '';
  return text;
}

/** Utterance audio at a level whisper hears well. The PC's microphone runs without automatic gain
 *  (as the iPad's, without voice processing), and a laptop's microphone array often delivers speech
 *  at −45 dBFS or less: whisper and its own speech check hear such audio badly. The speech (the
 *  loudest fifth of 20 ms frames, not the pauses) is raised to about −20 dBFS, by at most 24 dB and
 *  never past −1 dBFS at the peak; audio already loud enough is left exactly as it is. */
export function levelForRecognition(audio: Float32Array): Float32Array {
  const frame = 320;
  const energies: number[] = [];
  let peak = 0;
  for (let off = 0; off + frame <= audio.length; off += frame) {
    let sum = 0;
    for (let i = off; i < off + frame; i++) {
      const v = audio[i];
      sum += v * v;
      const a = v < 0 ? -v : v;
      if (a > peak) peak = a;
    }
    energies.push(sum / frame);
  }
  if (!energies.length || peak === 0) return audio;
  energies.sort((a, b) => b - a);
  const top = energies.slice(0, Math.max(1, Math.ceil(energies.length / 5)));
  const rms = Math.sqrt(top.reduce((sum, e) => sum + e, 0) / top.length);
  const gain = Math.min(0.1 / Math.max(rms, 1e-9), 15.85, 0.89 / peak);
  if (gain <= 1.05) return audio;
  const out = new Float32Array(audio.length);
  for (let i = 0; i < audio.length; i++) out[i] = audio[i] * gain;
  return out;
}

const other = (language: DetectedLanguage): DetectedLanguage => (language === 'ko' ? 'en' : 'ko');
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

export interface SpeechInputOptions {
  core: CoreAPI;
  whisper: WhisperServer;
  microphone: MicrophoneSource;
  /** The system's first preferred language. */
  preferredLanguage: DetectedLanguage;
}

export class SpeechInputService {
  static readonly voiceProcessingKey = 'JarvisVoiceProcessing';
  static get voiceProcessingPreferred(): boolean { return Defaults.get<boolean>(SpeechInputService.voiceProcessingKey) ?? false; }
  static set voiceProcessingPreferred(v: boolean) { Defaults.set(SpeechInputService.voiceProcessingKey, v); }
  /** Which device whisper runs on: "auto", "gpu" or "cpu" (the input check's "switch recogniser"). */
  static readonly engineKey = 'JarvisRecogniser';

  onPartial?: (text: string) => void;
  onUtterance?: (text: string, language: DetectedLanguage, confidence: number) => void;
  onState?: (state: VoiceState) => void;
  /** Push-to-talk ended without any recognised words. */
  onNothingHeard?: () => void;
  onWake?: (match: WakeMatch) => void;
  onSpeechActivity?: (speaking: boolean) => void;
  /** The voice of each utterance (pitch and spectrum), for telling the user's voice from others. */
  onVoice?: (features: VoiceFeatures) => void;
  onLevel?: (level: number) => void;
  onError?: (message: string) => void;
  /** One line for the input check (what the recogniser is doing; never the user's words). */
  onDiagnostic?: (line: string) => void;
  /** The recogniser keeps failing: the model manager may restart it (on the CPU). */
  onRecogniserTrouble?: (problem: string) => void;
  /** The input check asked for the other device (GPU ↔ CPU). */
  onSwitchEngine?: (engine: 'gpu' | 'cpu') => void;
  /** CI: what the recogniser heard (test speech only, never the user's). */
  onTestHeard?: (text: string) => void;
  /** The microphone delivers nothing but digital silence (true), or sound again (false): muted by the
   *  laptop's microphone key, or Windows does not let desktop apps use it. */
  onSilentMicrophone?: (silent: boolean) => void;

  private _state: VoiceState = { kind: 'off' };
  get state(): VoiceState { return this._state; }
  private set state(s: VoiceState) {
    const changed = s.kind !== this._state.kind || ('message' in s ? s.message : '') !== ('message' in this._state ? this._state.message : '');
    this._state = s;
    if (changed) this.onState?.(s);
  }

  /** The user holds the talk button: no automatic endpointing, everything heard is delivered on release. */
  pushToTalkActive = false;
  private deliveredDuringPushToTalk = false;
  /** Released, final words still being delivered (they still count as push-to-talk). */
  private releasingPushToTalk = false;
  private nameCommandTimer?: NodeJS.Timeout;
  private nameCommandText = '';

  private _mode: ListeningMode = 'wakeOnly';
  get mode(): ListeningMode { return this._mode; }
  set mode(m: ListeningMode) { const old = this._mode; this._mode = m; if (old !== m && this.isRunning) this.restartAll(); }
  private _languageMode: LanguageMode = 'auto';
  get languageMode(): LanguageMode { return this._languageMode; }
  set languageMode(m: LanguageMode) { const old = this._languageMode; this._languageMode = m; if (old !== m && this.isRunning) this.restartAll(); }
  preferredLanguage: DetectedLanguage;
  contextualStrings = ['Kyora', '쿄라', 'wake up Kyora', 'hologram', 'torus', '3D'];

  isRunning = false;
  private starting = false;
  private wantsRunning = false;
  private readonly core: CoreAPI;
  private readonly whisper: WhisperServer;
  private readonly mic: MicrophoneSource;
  private readonly router = new AudioRouter();
  private utterance: Utterance | null = null;
  private nextUtteranceId = 1;
  /** One whisper request at a time (the server works one at a time anyway). */
  private inflight = false;
  private lastUtteranceEnd = 0;
  private pendingBegin?: NodeJS.Timeout;
  private finalizing = false;
  private finalizeDeadline?: NodeJS.Timeout;
  private watchdog?: NodeJS.Timeout;
  /** Second endpoint: the words stopped changing (a short "네" / "yes", or a level detector kept busy
   *  by background sound). */
  private stabilityTimer?: NodeJS.Timeout;
  private lastPartial = '';
  /** Any words recognised since launch (then the microphone path demonstrably works). */
  private heardAnything = false;
  /** Speech onsets the level detector found, and when listening (re)started. */
  private speechOnsets = 0;
  private listeningSince = Date.now();
  private deafReported = false;
  private consecutiveFailures = 0;
  private engineRecoveries: number[] = [];
  private recoveringAudio = false;
  /** Digital silence was reported (and not yet followed by sound). */
  private silenceReported = false;

  constructor(options: SpeechInputOptions) {
    this.core = options.core;
    this.whisper = options.whisper;
    this.mic = options.microphone;
    this.preferredLanguage = options.preferredLanguage;
    this.router.onVAD = (event, onset) => this.handleVAD(event, onset);
    this.router.onLevel = (level) => this.onLevel?.(level);
    this.router.onSegment = (segment) => this.analyse(segment);
    this.router.onNeuralFailure = (reason) => {
      Log.voice.error(`Speech detector: the Silero network failed (${reason}); the energy detector takes over`);
      this.onDiagnostic?.(`Speech detector: network failed (${reason}); energy detector in use`);
    };
    this.mic.onBlock = (samples) => this.handleAudio(samples);
    this.whisper.on('status', () => this.updateRecogniserState());
  }

  /** `start()` is under way (starting the microphone). */
  get isStarting(): boolean { return this.starting; }

  /** The microphone delivers audio (AudioEngineHub.isCapturing in the original). */
  get isCapturing(): boolean { return this.mic.isCapturing; }

  /** The recogniser (whisper-server) is loaded and answering, and what it is doing. */
  get recogniserReady(): boolean { return this.whisper.ready; }
  get recogniserStatus(): string { return this.whisper.status; }
  get recogniserOnGPU(): boolean | null {
    // A GPU build that found no GPU runs on the CPU.
    return this.whisper.currentConfig ? this.whisper.currentConfig.gpu && this.whisper.gpuDevice !== null : null;
  }

  /** The Silero network that hears where speech begins and ends (null: the energy detector). */
  useNeuralVAD(vad: SileroVAD | null) {
    this.router.setNeural(vad);
    Log.voice.info(vad ? 'Speech detector: the Silero network hears speech (quiet speech and speech over fans too)' : 'Speech detector: energy (no network)');
    this.onDiagnostic?.(vad ? 'Speech detector: Silero network' : 'Speech detector: energy only');
  }
  get neuralVADLoaded(): boolean { return this.router.neuralLoaded; }
  /** The microphone delivers nothing but digital silence (muted or blocked). */
  get microphoneSilent(): boolean { return this.silenceReported; }

  /** Echo cancellation is on for the running microphone. */
  get voiceProcessingEnabled(): boolean { return this.mic.isCapturing && this.mic.echoCancellation; }

  /** Back to the default (echo cancellation off), as the input defaults reset does. */
  resetVoiceProcessing() { Defaults.remove(SpeechInputService.voiceProcessingKey); }

  /** Turn echo cancellation on or off (the microphone is reopened). */
  setVoiceProcessing(enabled: boolean) {
    SpeechInputService.voiceProcessingPreferred = enabled;
    if (this.isRunning && this.mic.echoCancellation !== enabled) this.recoverAudio(`echo cancellation ${enabled ? 'on' : 'off'}`, true);
  }

  // MARK: Lifecycle

  /** Start listening. Idempotent: any number of calls from anywhere start it once. */
  async start(): Promise<void> {
    this.wantsRunning = true;
    if (this.isRunning || this.starting) return;
    this.starting = true;
    try {
      this.state = { kind: 'starting' };
      let attempt = 0;
      for (;;) {
        CrashLog.breadcrumb('audio: starting microphone');
        try {
          await this.mic.start({ echoCancellation: SpeechInputService.voiceProcessingPreferred });
          break;
        } catch (e: any) {
          const reason = String(e?.message ?? e);
          if (e instanceof MicrophoneError && e.kind === 'denied') {
            this.state = { kind: 'denied' };
            this.onDiagnostic?.(`Permission missing: microphone (${reason})`);
            this.onError?.('마이크 권한이 꺼져 있습니다 (설정 › 개인 정보 및 보안 › 마이크) · Microphone permission denied');
            return;
          }
          attempt += 1;
          Log.voice.error(`Microphone start failed (attempt ${attempt}): ${reason}`);
          if (SpeechInputService.voiceProcessingPreferred) {
            // Echo cancellation is the usual reason the capture refuses to start: go without it.
            SpeechInputService.voiceProcessingPreferred = false;
            Log.voice.error('Microphone: retrying without echo cancellation');
          }
          if (attempt >= 6) {
            this.state = { kind: 'failed', message: reason };
            this.onError?.(`마이크를 시작하지 못했습니다 · Microphone unavailable: ${reason}`);
            return;
          }
          // The device is often busy for a moment (another app, a headset connecting): try again.
          await sleep(600 * 2 ** (attempt - 1));
          if (!this.wantsRunning) return;
        }
      }
      if (!this.wantsRunning) {
        this.mic.stop();
        this.state = { kind: 'off' };
        return;
      }
      this.isRunning = true;
      this.updateRecogniserState();
      this.router.resetHealth();
      this.speechOnsets = 0;
      this.listeningSince = Date.now();
      const languages = this.wantedLanguages.join('+');
      Log.voice.info(`Listening started (${languages}, whisper ${this.whisper.status})`);
      this.onDiagnostic?.(`Listening started: ${languages}, recogniser whisper (${this.whisper.status})`);
      CrashLog.breadcrumb('speech: starting recognizers');
      this.beginAll();
      this.startWatchdog();
      CrashLog.breadcrumb('speech: listening');
    } finally {
      this.starting = false;
    }
  }

  /** Listening, or why the recogniser cannot turn speech into words yet. */
  private updateRecogniserState() {
    if (!this.isRunning) return;
    const status = this.whisper.status;
    if (this.whisper.ready) this.state = { kind: 'listening' };
    else if (status === 'not installed') this.state = { kind: 'unavailable', ko: '음성 인식 모델이 아직 없습니다 — 첫 부팅 다운로드가 끝나면 바로 듣기 시작합니다', en: "The speech model isn't installed yet — listening starts as soon as the first-boot download finishes" };
    else if (status.startsWith('loading')) this.state = { kind: 'unavailable', ko: '음성 인식 모델을 불러오는 중입니다…', en: 'Loading the speech model…' };
    else if (status === 'crashed') this.state = { kind: 'unavailable', ko: '음성 인식기를 다시 시작하는 중입니다…', en: 'Restarting the speech recogniser…' };
    else this.state = { kind: 'unavailable', ko: '음성 인식기를 준비하는 중입니다…', en: 'Preparing the speech recogniser…' };
  }

  /** Make sure Kyora is listening (start it, or with `restart` begin recognition afresh). */
  ensureListening(restart = false) {
    if (!this.isRunning) { void this.start(); return; }
    if (!this.mic.isCapturing) this.recoverAudio('microphone capture was off');
    else if (restart) this.restartAll();
  }

  stop() {
    this.wantsRunning = false;
    this.isRunning = false;
    this.pushToTalkActive = false;
    this.releasingPushToTalk = false;
    clearTimeout(this.nameCommandTimer);
    this.state = { kind: 'off' };
    clearInterval(this.watchdog);
    clearTimeout(this.finalizeDeadline);
    this.finalizing = false;
    this.cancelAll();
    this.mic.stop();
  }

  /** The user typed or spoke in `language`: listen for it first. */
  noteLanguage(language: DetectedLanguage) {
    if (language === this.preferredLanguage) return;
    this.preferredLanguage = language;
  }

  // MARK: Utterances

  /** Languages to listen for right now. */
  get wantedLanguages(): DetectedLanguage[] {
    switch (this.languageMode) {
      case 'english': return ['en'];
      // While asleep also catch the English wake phrase.
      case 'korean': return this.mode === 'wakeOnly' ? ['ko', 'en'] : ['ko'];
      default: return [this.preferredLanguage, other(this.preferredLanguage)];
    }
  }

  /** The language partial results start in. */
  private partialLanguageFor(): string {
    if (this.languageMode === 'english') return 'en';
    if (this.languageMode === 'korean' && this.mode === 'conversation') return 'ko';
    return 'auto';
  }

  private beginAll() {
    if (!this.isRunning) return;
    this.finalizing = false;
    if (this.utterance) return;
    if (this.pushToTalkActive) {
      // Everything heard since the button went down belongs to the utterance.
      this.openUtterance(Math.max(this.lastUtteranceEnd, this.router.written - Math.round(0.15 * SAMPLE_RATE)), true);
    } else if (this.router.isSpeaking) {
      // Speech already under way (the user went on talking): keep it, from where the last one ended.
      this.openUtterance(Math.max(this.lastUtteranceEnd, this.router.written - Math.round(ONSET_LOOKBACK * SAMPLE_RATE)), false);
    }
  }

  private openUtterance(start: number, pushToTalk: boolean) {
    this.utterance = {
      id: this.nextUtteranceId++, start, end: null, began: Date.now(), pushToTalk, partialAt: 0,
      partialLanguage: this.partialLanguageFor(), hypotheses: new Map(), finalRequested: false, finalDone: false,
    };
  }

  private cancelAll() {
    clearTimeout(this.stabilityTimer);
    this.lastPartial = '';
    clearTimeout(this.pendingBegin);
    this.pendingBegin = undefined;
    if (this.utterance) this.lastUtteranceEnd = this.utterance.end ?? this.router.written;
    this.utterance = null;
  }

  /** Begin recognition afresh. */
  restartAll() {
    clearTimeout(this.finalizeDeadline);
    this.cancelAll();
    this.finalizing = false;
    if (!this.isRunning) return;
    // A moment for the cancelled work to wind down before listening again.
    this.lastUtteranceEnd = this.router.written;
    this.pendingBegin = setTimeout(() => { this.pendingBegin = undefined; this.beginAll(); }, 150);
  }

  private handleAudio(samples: Float32Array) {
    this.router.handle(samples);
    this.pump();
  }

  /** Starts the next whisper request: the final transcription when one is due, else a partial one. */
  private pump() {
    const u = this.utterance;
    if (!u || this.inflight || !this.isRunning || this.pendingBegin) return;
    if (u.finalRequested) {
      if (!u.finalDone) void this.runFinal(u);
      return;
    }
    if (!this.whisper.ready) return;
    const length = this.router.written - u.start;
    const grown = length - u.partialAt;
    // Partial results about every half second of new audio, less often when whisper is slow (CPU).
    const step = Math.max(0.5, 1.5 * this.whisper.expectedSeconds(length / SAMPLE_RATE)) * SAMPLE_RATE;
    if (length >= SAMPLE_RATE * 0.5 && grown >= step) void this.runPartial(u);
  }

  private prompt(): string { return this.contextualStrings.join(', '); }

  private async transcribe(audio: Float32Array, language: string): Promise<WhisperResult> {
    audio = levelForRecognition(audio);
    if (audio.length <= SAMPLE_RATE * WINDOW_SECONDS) return this.whisper.transcribe(audio, { language, prompt: this.prompt() });
    // Longer than whisper's window (a long push-to-talk): in parts, in the first part's language.
    const parts: WhisperResult[] = [];
    let lang = language;
    for (let off = 0; off < audio.length; off += SAMPLE_RATE * WINDOW_SECONDS) {
      const r = await this.whisper.transcribe(audio.subarray(off, off + SAMPLE_RATE * WINDOW_SECONDS), { language: lang, prompt: this.prompt() });
      if (lang === 'auto' && (r.language === 'ko' || r.language === 'en')) lang = r.language;
      parts.push(r);
    }
    const first = parts[0];
    return {
      ...first,
      text: parts.map((p) => p.text).join(' '),
      segments: parts.flatMap((p) => p.segments),
      confidence: parts.reduce((a, p) => a + p.confidence, 0) / parts.length,
      elapsed: parts.reduce((a, p) => a + p.elapsed, 0),
      audioSeconds: audio.length / SAMPLE_RATE,
    };
  }

  private hypothesisOf(r: WhisperResult, isFinal: boolean): Hypothesis {
    return { text: cleanTranscript(r), confidence: r.confidence, isFinal };
  }

  private async runPartial(u: Utterance) {
    this.inflight = true;
    const audio = this.router.recorded(u.start);
    u.partialAt = audio.length;
    try {
      const r = await this.transcribe(audio, u.partialLanguage);
      this.consecutiveFailures = 0;
      if (this.utterance !== u || u.finalRequested) return;
      const language = r.language === 'ko' || r.language === 'en' ? (r.language as DetectedLanguage) : null;
      if (u.partialLanguage === 'auto') {
        // Sure of the language: transcribe the rest of the utterance in it. Neither Korean nor
        // English (a short Korean clip heard as Japanese): the preferred language.
        const p = language ? r.languageProbabilities[language] : undefined;
        if (language && (p === undefined || p >= 0.8)) u.partialLanguage = language;
        else if (!language) { u.partialLanguage = this.preferredLanguage; return; }
      }
      if (!language) return;
      const h = this.hypothesisOf(r, false);
      await this.handleResult(u, new Map([[language, h]]), false);
    } catch (e: any) {
      this.noteFailure(e);
    } finally {
      this.inflight = false;
      this.pump();
    }
  }

  /** The final transcription of an utterance: both languages when whisper is not sure which. */
  private async runFinal(u: Utterance) {
    this.inflight = true;
    const audio = this.router.recorded(u.start, u.end ?? this.router.written);
    const hyps = new Map<DetectedLanguage, Hypothesis>();
    try {
      if (!(await this.whisper.whenReady())) {
        // Still loading or downloading (first start): not a failure of recognition.
        this.onDiagnostic?.(`Speech recogniser not ready (${this.whisper.status}): utterance skipped`);
      } else if (audio.length >= SAMPLE_RATE * 0.2) {
        if (this.languageMode === 'english') {
          hyps.set('en', this.hypothesisOf(await this.transcribe(audio, 'en'), true));
        } else if (this.languageMode === 'korean' && this.mode === 'conversation') {
          hyps.set('ko', this.hypothesisOf(await this.transcribe(audio, 'ko'), true));
        } else {
          const r = await this.transcribe(audio, 'auto');
          if (this.utterance !== u) return;
          const language = r.language === 'ko' || r.language === 'en' ? (r.language as DetectedLanguage) : null;
          if (language) hyps.set(language, this.hypothesisOf(r, true));
          const p = language ? r.languageProbabilities[language] : undefined;
          const sure = language !== null && (p === undefined || p >= 0.8);
          // Whisper's speech check found no speech at all: no other language will find words in it.
          const silent = !r.text.trim() && r.segments.length === 0;
          const needed: DetectedLanguage[] = sure || silent ? [] : (['ko', 'en'] as DetectedLanguage[]).filter((l) => !hyps.has(l));
          // Korean mode keeps a Korean hypothesis even while English was heard (the wake phrase).
          if (!silent && this.languageMode === 'korean' && !hyps.has('ko') && !needed.includes('ko')) needed.push('ko');
          for (const l of needed) {
            if (this.utterance !== u) return;
            hyps.set(l, this.hypothesisOf(await this.transcribe(audio, l), true));
          }
        }
      }
      this.consecutiveFailures = 0;
    } catch (e: any) {
      this.noteFailure(e);
    } finally {
      this.inflight = false;
    }
    if (this.utterance !== u) { this.pump(); return; }
    u.finalDone = true;
    await this.handleResult(u, hyps, true);
    this.pump();
  }

  private noteFailure(e: any) {
    this.consecutiveFailures += 1;
    const what = String(e?.message ?? e).slice(0, 160);
    const n = this.consecutiveFailures;
    Log.voice.error(`Recognition failed (x${n}): ${what}`);
    this.onDiagnostic?.(`Recognition failed: ${what} (x${n})`);
    if (n === 3) this.onRecogniserTrouble?.(what);
    if (n === 4) {
      this.state = { kind: 'failed', message: what };
      this.onError?.(`음성 인식이 계속 실패합니다 (${what}). 설정에서 음성 인식 모델 상태를 확인해 주십시오 · Speech recognition keeps failing; please check the speech model in Settings.`);
    }
  }

  // MARK: Results

  private async handleResult(u: Utterance, hyps: Map<DetectedLanguage, Hypothesis>, isFinal: boolean) {
    if (!this.isRunning || this.utterance !== u) return;
    for (const [language, h] of hyps) {
      if (h.text) {
        u.hypotheses.set(language, h);
        this.heardAnything = true;
        if (this.state.kind === 'failed') this.updateRecogniserState();
      } else if (isFinal) {
        // The final transcription found nothing in this language: the partial words were noise.
        u.hypotheses.delete(language);
      }
    }

    if (this.mode === 'wakeOnly') {
      for (const [language, h] of hyps) {
        if (!h.text) continue;
        const match = await this.core.wakeMatch(h.text).catch(() => null);
        if (this.utterance !== u || this.mode !== 'wakeOnly') return;
        if (match) {
          Log.voice.info(`Wake phrase heard (${language})`);
          this.acceptWake(match);
          return;
        }
        // A command addressed by name ("Kyora, open YouTube", "쿄라 음악 틀어줘") also wakes Kyora,
        // once the words stop changing (or the utterance is over).
        const named = await this.core.matchNamePrefix(h.text).catch(() => null);
        if (this.utterance !== u || this.mode !== 'wakeOnly') return;
        if (named) {
          if (isFinal) {
            Log.voice.info(`Named command heard while asleep (${language})`);
            this.acceptWake(named);
            return;
          }
          this.armNameCommand(h.text);
        } else if (isFinal && await isJustTheName(h.text, (w) => this.core.isAssistantName(w))) {
          // PC: being called ("Kyora!", "쿄라야") wakes Kyora too, and it answers.
          if (this.utterance !== u || this.mode !== 'wakeOnly') return;
          Log.voice.info(`Called by name while asleep (${language})`);
          this.acceptWake({ trailingCommand: '', confidence: 0.7, language });
          return;
        }
      }
      if (isFinal) this.utteranceEnded(u);
      return;
    }

    // Conversation.
    if (this.finalizing) {
      if (isFinal) this.deliverUtterance();
      return;
    }
    const best = this.bestHypothesis();
    if (best) {
      this.onPartial?.(best[0]);
      if (best[0] !== this.lastPartial) {
        this.lastPartial = best[0];
        this.armStabilityEndpoint();
      }
    }
    if (isFinal) {
      // A final result outside finalising (push-to-talk released while it ran): deliver it.
      this.finalize();
    }
  }

  /** A wake-mode utterance is over without a wake phrase: listen for the next one. */
  private utteranceEnded(u: Utterance) {
    if (this.utterance !== u) return;
    this.cancelAll();
    this.beginAll();
  }

  private acceptWake(match: WakeMatch) {
    clearTimeout(this.nameCommandTimer);
    this.nameCommandText = '';
    this.cancelAll();
    this.onWake?.(match);
    // `onWake` normally switches to conversation mode, which restarts recognition itself.
    if (this.isRunning && !this.utterance && !this.pendingBegin) this.restartAll();
  }

  private armNameCommand(text: string) {
    if (text === this.nameCommandText) return;
    this.nameCommandText = text;
    clearTimeout(this.nameCommandTimer);
    this.nameCommandTimer = setTimeout(async () => {
      if (this.mode !== 'wakeOnly' || this.nameCommandText !== text) return;
      const named = await this.core.matchNamePrefix(text).catch(() => null);
      if (!named || this.mode !== 'wakeOnly' || this.nameCommandText !== text) return;
      Log.voice.info('Named command heard while asleep (stable)');
      this.acceptWake(named);
    }, 1300);
  }

  // MARK: Push to talk

  /** The talk button went down: listen afresh, without automatic endpointing. */
  beginPushToTalk() {
    this.pushToTalkActive = true;
    this.deliveredDuringPushToTalk = false;
    clearTimeout(this.stabilityTimer);
    clearTimeout(this.finalizeDeadline);
    this.finalizing = false;
    if (this.mode !== 'conversation') this.mode = 'conversation'; else if (this.isRunning) this.restartAll();
    if (!this.isRunning) void this.start();
    Log.voice.info('Push to talk: listening');
  }

  /** The talk button came up: deliver what was heard (after a moment for the last word). */
  endPushToTalk() {
    if (!this.pushToTalkActive) return;
    setTimeout(() => {
      if (!this.pushToTalkActive) return;
      const u = this.utterance;
      // Whisper decides at the end whether there were words: anything with sound is transcribed.
      const heard = this.bestHypothesis() !== null || (u !== null && this.router.written - u.start > SAMPLE_RATE * 0.3);
      if (heard && u) {
        this.releasingPushToTalk = true;
        if (this.finalizing) return; // already delivering; deliverUtterance ends push-to-talk
        this.finalize(true);
      } else {
        this.pushToTalkActive = false;
        if (!this.deliveredDuringPushToTalk && !this.finalizing) {
          Log.voice.info('Push to talk: nothing heard');
          this.onNothingHeard?.();
          this.restartAll();
        }
      }
    }, 450);
  }

  // MARK: Endpointing

  private handleVAD(event: VADEvent, onset: number) {
    if (event.kind === 'speechStarted') {
      this.onSpeechActivity?.(true);
      if (this.isRunning && !this.finalizing && !this.utterance && !this.pendingBegin) {
        this.openUtterance(Math.max(onset, this.lastUtteranceEnd), false);
      }
      return;
    }
    const duration = event.duration;
    this.onSpeechActivity?.(false);
    if (duration > 0.4) this.noteSpeechOnset();
    if (!this.isRunning || this.pushToTalkActive) return;
    const u = this.utterance;
    if (!u) return;
    if (this.mode === 'conversation') {
      if (duration > 0.25) this.finalize();
      else if (!this.bestHypothesis()) this.cancelAll(); // a click, a knock: nothing to recognise
      return;
    }
    // Wake-only: the utterance is over; its final transcription decides (wake phrase or not).
    if (duration > 0.25 || u.hypotheses.size) {
      u.end = this.router.written;
      u.finalRequested = true;
      this.pump();
    } else {
      this.cancelAll();
    }
  }

  /** Sound that looked like speech ended. Several of them and still no words at all: say so. */
  private noteSpeechOnset() {
    this.speechOnsets += 1;
    if (!this.isRunning || this.heardAnything || this.speechOnsets < 6 || Date.now() - this.listeningSince <= 45_000) return;
    if (this.deafReported) return;
    this.deafReported = true;
    this.onDiagnostic?.('Whisper hears sound but returns no words');
  }

  private armStabilityEndpoint() {
    clearTimeout(this.stabilityTimer);
    const snapshot = this.lastPartial;
    this.stabilityTimer = setTimeout(() => {
      if (this.mode !== 'conversation' || this.finalizing || this.pushToTalkActive || this.lastPartial !== snapshot || !snapshot) return;
      this.finalize();
    }, 1800);
  }

  /** End the current utterance: transcribe it once more in full and wait briefly for the result. */
  finalize(fromPushToTalk = false) {
    const u = this.utterance;
    if (this.mode !== 'conversation' || this.finalizing || !u) return;
    if (this.pushToTalkActive && !fromPushToTalk && !this.releasingPushToTalk) return;
    this.finalizing = true;
    clearTimeout(this.stabilityTimer);
    if (u.end === null) u.end = this.router.written;
    if (!u.finalDone) u.finalRequested = true;
    clearTimeout(this.finalizeDeadline);
    // The iPad waited 1.4 s for the recognisers' final results; whisper gets as long as it needs on
    // this PC (measured), then the latest partial words are delivered.
    const seconds = (u.end - u.start) / SAMPLE_RATE;
    const passes = this.languageMode === 'auto' || (this.languageMode === 'korean' && this.mode !== 'conversation') ? 1.6 : 1;
    const expected = this.whisper.expectedSeconds(seconds) * passes;
    const wait = Math.max(1.4, expected * 1.5 + 0.2);
    const began = Date.now();
    const deadline = () => {
      if (!this.finalizing || this.utterance !== u) return;
      // No words yet and whisper still at work on them (the CPU recogniser, the GPU busy with the
      // language model): wait for them, up to 20 s, rather than lose what was said.
      if (!this.bestHypothesis() && !u.finalDone && (this.inflight || u.finalRequested) && Date.now() - began < 20_000) {
        this.finalizeDeadline = setTimeout(deadline, 500);
        return;
      }
      this.deliverUtterance();
    };
    this.finalizeDeadline = setTimeout(deadline, wait * 1000);
    if (u.finalDone) { this.deliverUtterance(); return; }
    this.pump();
  }

  private deliverUtterance() {
    clearTimeout(this.finalizeDeadline);
    const choice = this.bestHypothesis();
    this.cancelAll();
    this.finalizing = false;
    let delivered = false;
    if (choice) {
      const [text, language, confidence] = choice;
      const trimmed = text.trim();
      if (trimmed) {
        this.preferredLanguage = language;
        if (this.pushToTalkActive) this.deliveredDuringPushToTalk = true;
        delivered = true;
        this.onTestHeard?.(trimmed);
        this.onUtterance?.(trimmed, language, confidence);
      }
    }
    if (this.releasingPushToTalk) {
      this.releasingPushToTalk = false;
      this.pushToTalkActive = false;
      if (!delivered && !this.deliveredDuringPushToTalk) {
        Log.voice.info('Push to talk: nothing heard');
        this.onNothingHeard?.();
      }
    }
    this.beginAll();
  }

  /** Choose between the Korean and English hypotheses. */
  private bestHypothesis(): [string, DetectedLanguage, number] | null {
    const u = this.utterance;
    if (!u) return null;
    let best: [string, DetectedLanguage, number, number] | null = null;
    for (const [language, h] of u.hypotheses) {
      if (!h.text) continue;
      const hangul = hangulRatio(h.text);
      let score = h.confidence > 0 ? h.confidence : 0.5;
      if (language === 'ko') score += hangul > 0.5 ? 0.12 : -0.25;
      if (language === 'en') {
        if (hangul > 0) score -= 0.3;
        if (h.text.split(' ').filter(Boolean).length >= 2) score += 0.04;
      }
      if (language === this.preferredLanguage) score += 0.05;
      if (best === null || score > best[3]) best = [h.text, language, h.confidence, score];
    }
    return best ? [best[0], best[1], best[2]] : null;
  }

  // MARK: Voice of each utterance

  private analyse(segment: Float32Array) {
    void this.core.voiceFeatures(segment).then((features) => { if (features) this.onVoice?.(features); }).catch(() => {});
  }

  // MARK: Input check

  /** The input check's "switch recogniser": whisper on the other device, remembered from now on. */
  switchEngine() {
    const current = Defaults.string(SpeechInputService.engineKey) ?? 'auto';
    const onGPU = current === 'auto' ? this.whisper.currentConfig?.gpu !== false : current === 'gpu';
    const next: 'gpu' | 'cpu' = onGPU ? 'cpu' : 'gpu';
    Defaults.set(SpeechInputService.engineKey, next);
    this.onDiagnostic?.('Recogniser switched by hand: whisper on the ' + next.toUpperCase());
    this.onSwitchEngine?.(next);
    if (this.isRunning) this.restartAll(); else void this.start();
  }

  /** The recogniser, for the input check. */
  get diagnosticsSummary(): string {
    const parts = [`whisper (${this.whisper.label || 'not configured'})`, this.whisper.status];
    const cfg = this.whisper.currentConfig;
    if (cfg) parts.push(cfg.gpu ? 'GPU' : 'CPU');
    const expected = this.whisper.expectedSeconds(3);
    if (expected) parts.push(`~${expected.toFixed(2)} s per utterance`);
    parts.push('utterance: ' + (this.utterance ? `${((this.router.written - this.utterance.start) / SAMPLE_RATE).toFixed(1)} s` : 'none'));
    parts.push('languages: ' + this.wantedLanguages.join('+'));
    parts.push('choice: ' + (Defaults.string(SpeechInputService.engineKey) ?? 'auto'));
    return parts.join(' · ');
  }

  /** The microphone signal, for the input check. */
  get microphoneSummary(): string {
    const h = this.router.health();
    const parts = [this.mic.isCapturing ? 'capturing' : 'microphone OFF'];
    parts.push(`${h.buffers} buffers`);
    parts.push(`last ${h.sinceLastBuffer.toFixed(1)} s ago`);
    parts.push(`sound ${h.sinceLastSound.toFixed(1)} s ago`);
    if (h.speaking) parts.push('speech now');
    if (this.voiceProcessingEnabled) parts.push('echo cancellation on');
    parts.push(`onsets ${this.speechOnsets}`);
    parts.push('detector: ' + this.router.detectorSummary);
    if (this.silenceReported) parts.push('DIGITAL SILENCE (muted or blocked)');
    return parts.join(' · ');
  }

  // MARK: Automated tests

  /** Behave as if the recogniser had just heard `text` (CI has no microphone): the same wake,
   *  named-command and utterance paths as real recognition. */
  async simulateHeard(text: string, language: DetectedLanguage) {
    Log.voice.info(`Simulated speech (${language})`);
    if (this.mode === 'wakeOnly') {
      const match = (await this.core.wakeMatch(text).catch(() => null)) ?? (await this.core.matchNamePrefix(text).catch(() => null));
      if (match) this.onWake?.(match);
    } else {
      this.onPartial?.(text);
      this.onUtterance?.(text, language, 0.9);
    }
  }

  /** CI: listen to audio given to `feedTestAudio` instead of the microphone — the real recogniser,
   *  endpointing, language choice and delivery. False when the recogniser is not running. */
  async startFeedOnly(): Promise<boolean> {
    if (!(await this.whisper.whenReady(60_000))) return false;
    this.wantsRunning = true;
    this.isRunning = true;
    this.state = { kind: 'listening' };
    this.router.resetHealth();
    this.beginAll();
    return true;
  }

  /** CI: feed audio as if the microphone had heard it, in 100 ms blocks at real-time pace. */
  async feedTestAudio(samples: Float32Array) {
    const block = SAMPLE_RATE / 10;
    const began = performance.now();
    for (let off = 0, due = 0; off < samples.length; off += block) {
      this.handleAudio(samples.slice(off, off + block));
      due += Math.min(block, samples.length - off) / SAMPLE_RATE;
      const wait = due * 1000 - (performance.now() - began);
      if (wait > 0) await sleep(wait);
    }
  }

  // MARK: Watchdog

  private startWatchdog() {
    clearInterval(this.watchdog);
    this.watchdog = setInterval(() => this.checkHealth(), 2000);
  }

  private checkHealth() {
    if (!this.isRunning) return;
    const signal = this.router.health();
    // The microphone stopped delivering audio (device unplugged, the audio renderer reloaded…).
    if (signal.sinceLastBuffer > 3) {
      this.recoverAudio(`no microphone audio for ${Math.floor(signal.sinceLastBuffer)} s`);
      return;
    }
    // Echo cancellation delivering only digital silence: fall back to the plain microphone.
    if (this.voiceProcessingEnabled && !this.heardAnything && signal.buffers > 200 && signal.sinceLastSound > 6 && !this.mic.isPlaying) {
      Log.voice.error('Microphone delivers digital silence with echo cancellation; turning it off');
      this.onError?.('에코 제거를 끄고 마이크를 다시 연결했습니다 · Echo cancellation was muting the microphone; it is now off.');
      this.setVoiceProcessing(false);
      this.router.resetHealth();
      this.restartAll();
      return;
    }
    // Nothing but digital silence (every sample exactly zero) whatever the echo setting: Windows gives
    // a desktop app silence when it may not use the microphone, and so does the microphone key of a
    // laptop. A quiet room is never exactly zero. Said once, and again only after sound came back.
    // (With echo cancellation on, the fallback above goes first: that silence may be its doing.)
    const echoFirst = this.voiceProcessingEnabled && !this.heardAnything;
    if (!this.silenceReported && !echoFirst && signal.buffers > 80 && signal.sinceLastSound > 8 && !this.recoveringAudio) {
      this.silenceReported = true;
      Log.voice.error('Microphone delivers only digital silence (muted, or blocked for desktop apps)');
      this.onDiagnostic?.('Microphone delivers digital silence: muted (microphone key) or blocked for desktop apps');
      this.onSilentMicrophone?.(true);
    } else if (this.silenceReported && signal.sinceRealSound < 1) {
      this.silenceReported = false;
      Log.voice.info('Microphone: sound again after digital silence');
      this.onDiagnostic?.('Microphone sound is back');
      this.onSilentMicrophone?.(false);
    }
    if (this.finalizing) return;
    // A wake-mode utterance that went on and on without words (a television): start afresh.
    const u = this.utterance;
    if (u && this.mode === 'wakeOnly' && !signal.speaking && !u.finalRequested && this.router.written - u.start > SAMPLE_RATE * 20) {
      this.cancelAll();
      this.beginAll();
    }
  }

  /** Restart the microphone (rate-limited so a broken device cannot cause a restart storm). */
  private recoverAudio(reason: string, force = false) {
    if (this.recoveringAudio) return;
    const now = Date.now();
    this.engineRecoveries = this.engineRecoveries.filter((t) => now - t < 60_000);
    if (!force && this.engineRecoveries.length >= 5) return;
    this.engineRecoveries.push(now);
    this.recoveringAudio = true;
    Log.voice.error(`Restarting audio input: ${reason}`);
    void this.mic.restart({ echoCancellation: SpeechInputService.voiceProcessingPreferred }).then(() => {
      this.recoveringAudio = false;
      if (!this.isRunning) return;
      this.router.resetHealth();
      this.restartAll();
    }, (e: any) => {
      this.recoveringAudio = false;
      Log.voice.error(`Audio input restart failed: ${e?.message ?? e}`);
    });
  }
}
