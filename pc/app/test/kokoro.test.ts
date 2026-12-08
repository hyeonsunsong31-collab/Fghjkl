// The English voice: the original's post-processing rules exactly, and (with a downloaded model:
// KYORA_KOKORO_DIR) real synthesis through kyora-core's phonemizer and onnxruntime.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { CoreAPI } from '../src/main/core/CoreAPI';
import { KyoraCore } from '../src/main/core/KyoraCore';
import { KokoroEngine, fadeIn, trimTrailingArtifacts } from '../src/main/voice/KokoroEngine';

const here = path.dirname(fileURLToPath(import.meta.url));
const exe = process.env.KYORA_CORE
  ?? path.resolve(here, '../../core-host/.stage/.build/release', process.platform === 'win32' ? 'kyora-core.exe' : 'kyora-core');
const kokoroDir = process.env.KYORA_KOKORO_DIR;
const rate = 24_000;

function tone(seconds: number, amplitude: number, seed = 1): Float32Array {
  const out = new Float32Array(Math.round(seconds * rate));
  let s = seed;
  for (let i = 0; i < out.length; i++) {
    s = (s * 1103515245 + 12345) >>> 0;
    out[i] = amplitude * Math.sin(i * 0.07) * (0.6 + 0.4 * (s / 2 ** 32));
  }
  return out;
}

function rms(a: Float32Array, from = 0, to = a.length) {
  let e = 0;
  for (let i = from; i < to; i++) e += a[i] * a[i];
  return Math.sqrt(e / Math.max(1, to - from));
}

function wav(file: string, samples: Float32Array) {
  const b = Buffer.alloc(44 + samples.length * 2);
  b.write('RIFF', 0); b.writeUInt32LE(36 + samples.length * 2, 4); b.write('WAVEfmt ', 8); b.writeUInt32LE(16, 16);
  b.writeUInt16LE(1, 20); b.writeUInt16LE(1, 22); b.writeUInt32LE(rate, 24); b.writeUInt32LE(rate * 2, 28);
  b.writeUInt16LE(2, 32); b.writeUInt16LE(16, 34); b.write('data', 36); b.writeUInt32LE(samples.length * 2, 40);
  samples.forEach((v, i) => b.writeInt16LE(Math.round(Math.max(-1, Math.min(1, v)) * 32767), 44 + i * 2));
  fs.writeFileSync(file, b);
}

describe('Kokoro post-processing (KokoroEngine.swift)', () => {
  it('cuts the quiet tail after speech, fades the last 10 ms and clips', () => {
    const speech = tone(1, 0.3);
    const tail = tone(0.4, 0.004, 7);
    const audio = new Float32Array(speech.length + tail.length);
    audio.set(speech); audio.set(tail, speech.length);
    audio[100] = 1.7;
    const out = trimTrailingArtifacts(audio);
    // Kept: the speech plus at most one window (50 ms) of what follows it.
    expect(out.length).toBeGreaterThan(speech.length - 1200);
    expect(out.length).toBeLessThanOrEqual(speech.length + 1200);
    expect(out[out.length - 1]).toBeCloseTo(0, 3);
    expect(Math.abs(out[out.length - 120])).toBeLessThanOrEqual(Math.abs(audio[out.length - 120]) + 1e-6);
    expect(out[100]).toBe(1);
  });

  it('keeps audio that is loud to the end, and leaves very short audio alone', () => {
    const loud = tone(0.5, 0.3);
    expect(trimTrailingArtifacts(loud.slice()).length).toBe(loud.length);
    const short = tone(0.08, 0.001);
    expect(trimTrailingArtifacts(short)).toBe(short);
  });

  it('fades in the first 5 ms', () => {
    const a = new Float32Array(1000).fill(0.5);
    fadeIn(a);
    expect(a[0]).toBe(0);
    expect(a[60]).toBeCloseTo(0.25, 5);
    expect(a[120]).toBe(0.5);
  });
});

describe.skipIf(!kokoroDir || !fs.existsSync(exe))('Kokoro synthesis (downloaded model)', () => {
  const core = new KyoraCore(exe);
  const engine = new KokoroEngine(new CoreAPI(core), kokoroDir ?? '');
  beforeAll(async () => { await core.start(); await engine.load(); }, 120_000);
  afterAll(async () => { await engine.free(); await core.stop(); });

  it('speaks the wake reply in Emma\'s voice, ending with the 1/12 s pause', async () => {
    expect(engine.installed).toBe(true);
    expect(engine.availableVoices).toEqual(['bf_alice', 'bf_emma', 'bf_isabella', 'bf_lily']);
    const began = performance.now();
    const audio = await engine.synthesize('Kyora at your service, sir.', 'bf_emma', 1);
    const seconds = audio.length / rate;
    const took = (performance.now() - began) / 1000;
    console.log(`wake reply: ${seconds.toFixed(2)} s of audio in ${took.toFixed(2)} s (${(seconds / took).toFixed(1)}× real time)`);
    if (process.env.KYORA_KOKORO_WAV) wav(path.join(process.env.KYORA_KOKORO_WAV, 'wake-emma.wav'), audio);
    expect(seconds).toBeGreaterThan(1);
    expect(seconds).toBeLessThan(4);
    expect(rms(audio)).toBeGreaterThan(0.02);
    expect(rms(audio, audio.length - 2000)).toBe(0);
    expect(Math.max(...audio.map(Math.abs))).toBeLessThanOrEqual(1);
  }, 60_000);

  it('splits long text into chunks with pauses, and speaks faster at a higher rate', async () => {
    const long = 'The James Webb Space Telescope orbits the Sun near the second Lagrange point, about one and a half million kilometres from Earth. '
      + 'It observes in infrared, which lets it see through clouds of dust and catch the light of the very first galaxies, sir.';
    const chunks = await core.call<{ ids: number[] }[]>('kokoro.chunks', { h: (engine as any).phonemizer, text: long });
    expect(chunks.length).toBeGreaterThan(1);
    const normal = await engine.synthesize(long, 'bf_isabella', 1);
    const fast = await engine.synthesize(long, 'bf_isabella', 1.3);
    if (process.env.KYORA_KOKORO_WAV) wav(path.join(process.env.KYORA_KOKORO_WAV, 'long-isabella.wav'), normal);
    expect(fast.length).toBeLessThan(normal.length * 0.9);
    // A silent 1/12 s after the first chunk.
    let silentRun = 0, longest = 0;
    for (let i = 0; i < normal.length - 2000; i++) { silentRun = normal[i] === 0 ? silentRun + 1 : 0; longest = Math.max(longest, silentRun); }
    expect(longest).toBeGreaterThanOrEqual(2000);
  }, 120_000);

  it('gives a lone pause mark only a short breath (as the iPad did: it is one token)', async () => {
    const audio = await engine.synthesize('…', 'bf_emma', 1);
    expect(audio.length / rate).toBeLessThan(0.75);
  }, 30_000);
});
