// The microphone path: Silero's speech detector, the level whisper gets, being called by name, and
// the whole of SpeechInputService with a scripted recogniser (quiet speech, speech over fans, a
// muted microphone). KYORA_SILERO_MODEL=…/silero_vad.onnx also runs the real network.
import fs from 'node:fs';
import { EventEmitter } from 'node:events';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { NeuralSpeechDetector, SileroVAD } from '../src/main/voice/SileroVAD';
import { levelForRecognition, SpeechInputService, type MicrophoneSource } from '../src/main/voice/SpeechInputService';
import { isJustTheName } from '../src/main/voice/AssistantName';
import type { WhisperResult } from '../src/main/voice/WhisperServer';

const SR = 16_000;
const rms = (a: Float32Array) => Math.sqrt(a.reduce((s, v) => s + v * v, 0) / Math.max(1, a.length));
const dbfs = (a: Float32Array) => 20 * Math.log10(Math.max(rms(a), 1e-9));

function rng(seed: number) {
  return () => {
    seed |= 0; seed = (seed + 0x6d2b79f5) | 0;
    let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

/** Speech-like sound: a voiced tone with syllable-rate loudness changes, at `db` dBFS. */
function voice(seconds: number, db: number, seed = 1): Float32Array {
  const n = Math.round(seconds * SR);
  const r = rng(seed);
  const out = new Float32Array(n);
  for (let i = 0; i < n; i++) {
    const t = i / SR;
    const syllable = 0.55 + 0.45 * Math.sin(2 * Math.PI * 4 * t);
    out[i] = syllable * (Math.sin(2 * Math.PI * 180 * t) + 0.5 * Math.sin(2 * Math.PI * 360 * t) + 0.25 * Math.sin(2 * Math.PI * 720 * t) + 0.1 * (r() * 2 - 1));
  }
  const g = Math.pow(10, db / 20) / rms(out);
  for (let i = 0; i < n; i++) out[i] *= g;
  return out;
}

/** A laptop's fans: brown-ish noise with a hum, at `db` dBFS. */
function fans(seconds: number, db: number, seed = 7): Float32Array {
  const n = Math.round(seconds * SR);
  const r = rng(seed);
  const out = new Float32Array(n);
  let b = 0;
  for (let i = 0; i < n; i++) {
    const w = r() * 2 - 1;
    b = 0.98 * b + 0.2 * w;
    out[i] = b + 0.3 * w + 0.2 * Math.sin(2 * Math.PI * 120 * i / SR);
  }
  const g = Math.pow(10, db / 20) / rms(out);
  for (let i = 0; i < n; i++) out[i] *= g;
  return out;
}

function concat(...parts: Float32Array[]): Float32Array {
  const out = new Float32Array(parts.reduce((s, p) => s + p.length, 0));
  let o = 0;
  for (const p of parts) { out.set(p, o); o += p.length; }
  return out;
}

function mix(a: Float32Array, b: Float32Array): Float32Array {
  const out = new Float32Array(Math.max(a.length, b.length));
  for (let i = 0; i < out.length; i++) out[i] = (a[i] ?? 0) + (b[i] ?? 0);
  return out;
}

describe('NeuralSpeechDetector', () => {
  it('begins after two speech blocks and ends after the hangover, with the speech duration', () => {
    const d = new NeuralSpeechDetector();
    const events: string[] = [];
    const feed = (p: number, blocks: number) => {
      for (let i = 0; i < blocks; i++) {
        const e = d.process(p, 0.1);
        if (e) events.push(e.kind === 'speechStarted' ? 'start' : `end ${e.duration.toFixed(1)}`);
      }
    };
    feed(0.1, 5);
    feed(0.9, 1);
    expect(events).toEqual([]);
    feed(0.2, 1);
    feed(0.9, 2);
    expect(events).toEqual(['start']);
    feed(0.9, 10);
    // Between the thresholds (0.35…0.5) speech goes on.
    feed(0.4, 5);
    expect(events).toEqual(['start']);
    feed(0.1, 9);
    expect(events).toEqual(['start', 'end 1.7']);
  });

  it('never stays in speech for more than 15 s', () => {
    const d = new NeuralSpeechDetector();
    let ended: number | null = null;
    for (let i = 0; i < 200 && ended === null; i++) {
      const e = d.process(0.95, 0.1);
      if (e?.kind === 'speechEnded') ended = e.duration;
    }
    // (Tenths of a second add up as the energy detector's do: it ends within one block of 15 s.)
    expect(ended).toBeGreaterThanOrEqual(15);
    expect(ended).toBeLessThan(15.11);
    expect(d.isSpeaking).toBe(false);
  });
});

describe('levelForRecognition', () => {
  it('raises quiet speech to about −20 dBFS and leaves loud speech alone', () => {
    const quiet = concat(new Float32Array(SR / 2), voice(1.5, -48), new Float32Array(SR / 2));
    const raised = levelForRecognition(quiet);
    const speech = raised.subarray(SR / 2, SR / 2 + 1.5 * SR);
    expect(dbfs(speech)).toBeGreaterThan(-26);
    expect(dbfs(speech)).toBeLessThan(-17);
    const loud = voice(1.5, -18);
    expect(levelForRecognition(loud)).toBe(loud);
  });

  it('raises by at most 24 dB, never past −1 dBFS, and leaves digital silence alone', () => {
    const faint = voice(1, -80);
    expect(dbfs(levelForRecognition(faint)) - dbfs(faint)).toBeLessThan(24.1);
    const clicky = voice(1, -50);
    clicky[100] = 0.5;
    const out = levelForRecognition(clicky);
    expect(Math.max(...out.map(Math.abs))).toBeLessThanOrEqual(0.8901);
    const zeros = new Float32Array(SR);
    expect(levelForRecognition(zeros)).toBe(zeros);
  });
});

describe('isJustTheName', () => {
  const name = async (w: string) => ['kyora', 'kiora', 'kyra'].includes(w);
  it('is being called, and nothing more', async () => {
    for (const t of ['Kyora!', 'Kyora?', 'Hey Kyora.', 'kiora', '쿄라야', '쿄라!', '교라', 'ok, Kyora']) expect(await isJustTheName(t, name), t).toBe(true);
    for (const t of ['Kyora, open YouTube', '쿄라 음악 틀어줘', 'hey', 'Korea', '켜라', '', 'Kyora Kyora']) expect(await isJustTheName(t, name), t).toBe(false);
  });
});

// SpeechInputService with a scripted recogniser ---------------------------------------------------

class FakeMicrophone implements MicrophoneSource {
  isCapturing = false;
  echoCancellation = false;
  isPlaying = false;
  onBlock?: (samples: Float32Array) => void;
  async start() { this.isCapturing = true; }
  async restart() { this.isCapturing = true; }
  stop() { this.isCapturing = false; }
  /** 100 ms blocks, as the audio worklet sends them. */
  async play(samples: Float32Array) {
    for (let off = 0; off < samples.length; off += SR / 10) {
      this.onBlock?.(samples.slice(off, off + SR / 10));
      // The network's answers are promises: let them settle as the real 100 ms would.
      for (let i = 0; i < 6; i++) await Promise.resolve();
      await vi.advanceTimersByTimeAsync(100);
    }
  }
}

/** Hears "Kyora, what time is it?" in any audio louder than −70 dBFS (whisper hears quiet speech
 *  well once it gets it; the question is whether it gets it). */
class FakeWhisper extends EventEmitter {
  ready = true;
  status = 'ready fake';
  label = 'fake';
  gpuDevice = null;
  currentConfig = { gpu: false } as any;
  requests: number[] = [];
  async whenReady() { return true; }
  expectedSeconds() { return 0.2; }
  async transcribe(samples: Float32Array, opts: { language: string }): Promise<WhisperResult> {
    this.requests.push(samples.length / SR);
    const words = dbfs(samples) > -70 && samples.length > SR * 0.6;
    const text = words ? 'Kyora, what time is it?' : '';
    return {
      text, language: opts.language === 'auto' ? 'en' : opts.language, languageProbabilities: { en: 0.97 }, confidence: words ? 0.9 : 0,
      segments: words ? [{ text, avgLogprob: -0.2, noSpeechProb: 0.01, probabilities: [0.9] }] : [], elapsed: 0.2, audioSeconds: samples.length / SR,
    };
  }
}

/** The network, by script: speech probability from how voice-like the block is (the test's voice
 *  has energy at 180 Hz; fans do not). */
class ScriptedNetwork {
  windows = 0;
  async process(samples: Float32Array) {
    this.windows += 1;
    let re = 0, im = 0;
    for (let i = 0; i < samples.length; i++) { re += samples[i] * Math.cos(2 * Math.PI * 180 * i / SR); im += samples[i] * Math.sin(2 * Math.PI * 180 * i / SR); }
    const tone = Math.sqrt(re * re + im * im) / samples.length;
    return tone / Math.max(rms(samples), 1e-9) > 0.2 ? 0.95 : 0.03;
  }
  reset() {}
}

const core = {
  wakeMatch: async () => null,
  // As the core's: the name first, then at least two more letters.
  matchNamePrefix: async (t: string) => {
    const tail = t.replace(/^kyora/i, '').replace(/^[\p{P}\s]+|[\p{P}\s]+$/gu, '');
    return /^kyora\b/i.test(t) && tail.length >= 2 ? { trailingCommand: tail, confidence: 0.75, language: 'en' } : null;
  },
  isAssistantName: async (w: string) => w === 'kyora',
  voiceFeatures: async () => null,
} as any;

function service(neural: boolean) {
  const mic = new FakeMicrophone();
  const whisper = new FakeWhisper();
  const s = new SpeechInputService({ core, whisper: whisper as any, microphone: mic, preferredLanguage: 'en' });
  if (neural) s.useNeuralVAD(new ScriptedNetwork() as unknown as SileroVAD);
  const heard: string[] = [];
  s.onUtterance = (text) => heard.push(text);
  const woke: string[] = [];
  s.onWake = (m) => woke.push(m.trailingCommand);
  return { s, mic, whisper, heard, woke };
}

describe('SpeechInputService', () => {
  afterEach(() => { vi.useRealTimers(); });

  it('hears speech at a normal level with either detector', async () => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout', 'setInterval', 'clearInterval', 'performance', 'Date'] });
    for (const neural of [false, true]) {
      const { s, mic, heard } = service(neural);
      s.mode = 'conversation';
      await s.start();
      await mic.play(concat(new Float32Array(SR * 2), voice(1.6, -28), new Float32Array(SR * 3)));
      await vi.advanceTimersByTimeAsync(3000);
      expect(heard, neural ? 'network' : 'energy').toEqual(['Kyora, what time is it?']);
      s.stop();
    }
  });

  it('hears quiet speech (−56 dBFS) only with the network', async () => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout', 'setInterval', 'clearInterval', 'performance', 'Date'] });
    const room = (sec: number) => { const r = rng(5); const a = new Float32Array(Math.round(sec * SR)); for (let i = 0; i < a.length; i++) a[i] = (r() * 2 - 1) * 0.0002; return a; };
    const audio = concat(room(2), mix(voice(1.6, -56), room(1.6)), room(3));
    const energy = service(false);
    energy.s.mode = 'conversation';
    await energy.s.start();
    await energy.mic.play(audio);
    await vi.advanceTimersByTimeAsync(3000);
    expect(energy.heard).toEqual([]);
    energy.s.stop();
    const neural = service(true);
    neural.s.mode = 'conversation';
    await neural.s.start();
    await neural.mic.play(audio);
    await vi.advanceTimersByTimeAsync(3000);
    expect(neural.heard).toEqual(['Kyora, what time is it?']);
    neural.s.stop();
  });

  it('hears speech over loud fans with the network, and the fans alone are never an utterance', async () => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout', 'setInterval', 'clearInterval', 'performance', 'Date'] });
    const noise = fans(9, -34);
    const speech = concat(new Float32Array(SR * 4), voice(1.6, -30), new Float32Array(Math.round(SR * 3.4)));
    const { s, mic, heard, whisper } = service(true);
    s.mode = 'conversation';
    await s.start();
    await mic.play(mix(noise, speech));
    await vi.advanceTimersByTimeAsync(3000);
    expect(heard).toEqual(['Kyora, what time is it?']);
    // Only the sentence went to the recogniser (partial and final passes), never seconds of fans.
    expect(Math.max(...whisper.requests)).toBeLessThan(4);
    s.stop();
  });

  it('wakes when called by name while asleep', async () => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout', 'setInterval', 'clearInterval', 'performance', 'Date'] });
    const { s, mic, whisper, woke } = service(true);
    whisper.transcribe = async function (samples: Float32Array, opts: { language: string }) {
      const words = dbfs(samples) > -70 && samples.length > SR * 0.6;
      return { text: words ? 'Kyora!' : '', language: 'en', languageProbabilities: { en: 0.9 }, confidence: 0.9, segments: words ? [{ text: 'Kyora!', avgLogprob: -0.2, noSpeechProb: 0, probabilities: [0.9] }] : [], elapsed: 0.1, audioSeconds: samples.length / SR } as WhisperResult;
    };
    s.mode = 'wakeOnly';
    await s.start();
    await mic.play(concat(new Float32Array(SR), voice(0.8, -30), new Float32Array(SR * 2)));
    await vi.advanceTimersByTimeAsync(2000);
    expect(woke).toEqual(['']);
    s.stop();
  });

  it('says so when the microphone delivers only digital silence, and when sound returns', async () => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout', 'setInterval', 'clearInterval', 'performance', 'Date'] });
    const { s, mic } = service(false);
    const silent: boolean[] = [];
    s.onSilentMicrophone = (v) => silent.push(v);
    await s.start();
    await mic.play(new Float32Array(SR * 12));
    expect(silent).toEqual([true]);
    expect(s.microphoneSummary).toContain('DIGITAL SILENCE');
    await mic.play(fans(3, -60));
    expect(silent).toEqual([true, false]);
    s.stop();
  });
});

const model = process.env.KYORA_SILERO_MODEL;
describe.skipIf(!model || !fs.existsSync(model))('SileroVAD (the real network)', () => {
  it('finds speech in quiet and noisy audio and nothing in the fans', async () => {
    const vad = await SileroVAD.open(model!);
    expect(vad).not.toBeNull();
    const speechFile = process.env.KYORA_SILERO_SPEECH;
    if (!speechFile) return;
    const b = fs.readFileSync(speechFile);
    const speech = new Float32Array((b.length - 44) / 2).map((_, i) => b.readInt16LE(44 + i * 2) / 32768);
    for (const [speechDB, fanDB] of [[-50, null], [-30, -32]] as const) {
      vad!.reset();
      const g = Math.pow(10, speechDB / 20) / rms(speech.filter((v) => Math.abs(v) > 0.01));
      let audio = concat(new Float32Array(SR * 2), speech.map((v) => v * g), new Float32Array(SR * 2));
      if (fanDB !== null) audio = mix(audio, fans(audio.length / SR, fanDB));
      const probs: number[] = [];
      for (let off = 0; off + SR / 10 <= audio.length; off += SR / 10) probs.push(await vad!.process(audio.slice(off, off + SR / 10)));
      const during = probs.slice(21, 20 + Math.floor(speech.length / (SR / 10)));
      const before = probs.slice(0, 18);
      expect(Math.max(...during), `speech ${speechDB} dB`).toBeGreaterThan(0.8);
      expect(Math.max(...before), `background ${fanDB}`).toBeLessThan(0.3);
    }
  });
});
