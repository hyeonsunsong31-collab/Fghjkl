// Ports that must behave exactly like the original Swift Core: the same inputs through the
// TypeScript code and through kyora-core (the original Core compiled for this machine).
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { KyoraCore } from '../src/main/core/KyoraCore';
import { VoiceActivityDetector, hangulRatio } from '../src/main/voice/VoiceActivityDetector';

const here = path.dirname(fileURLToPath(import.meta.url));
const exe = process.env.KYORA_CORE
  ?? path.resolve(here, '../../core-host/.stage/.build/release', process.platform === 'win32' ? 'kyora-core.exe' : 'kyora-core');
const available = fs.existsSync(exe);

/** A seeded generator, so the signal is the same on every run and machine. */
function rng(seed: number) {
  let s = seed >>> 0;
  return () => { s = (s * 1664525 + 1013904223) >>> 0; return s / 2 ** 32; };
}

/** Microphone levels: quiet rooms, speech bursts with pauses, a 16 s stretch of loud music, a noisier room. */
function signal(seed: number): { db: number; duration: number }[] {
  const r = rng(seed);
  const out: { db: number; duration: number }[] = [];
  const add = (seconds: number, level: () => number) => {
    for (let t = 0; t < seconds;) { const d = [0.02, 0.032, 0.064][Math.floor(r() * 3)]; out.push({ db: level(), duration: d }); t += d; }
  };
  add(2, () => -62 + r() * 4);
  for (let i = 0; i < 6; i++) { add(0.4 + r() * 2.5, () => -28 + r() * 10); add(0.2 + r() * 1.4, () => -60 + r() * 5); }
  add(16, () => -30 + r() * 4);
  add(1.5, () => -58 + r() * 3);
  add(1, () => -44 + r() * 6);
  for (let i = 0; i < 4; i++) { add(0.1 + r() * 0.3, () => -20 + r() * 6); add(0.9 + r() * 0.5, () => -61); }
  return out;
}

describe.skipIf(!available)('golden: TypeScript ports vs kyora-core', () => {
  const core = new KyoraCore(exe);
  beforeAll(async () => { await core.start(); }, 30_000);
  afterAll(async () => { await core.stop(); });

  it('detects speech exactly like the Core\'s VoiceActivityDetector', async () => {
    for (const seed of [1, 2026, 77_777]) {
      const vad = new VoiceActivityDetector();
      const h = (await core.call<{ h: string }>('vad.create', {})).h;
      let events = 0;
      for (const [i, step] of signal(seed).entries()) {
        const mine = vad.process(step.db, step.duration);
        const theirs = await core.call<{ event?: string; duration?: number; isSpeaking: boolean; noiseFloorDB: number; meter: number }>('vad.process', { h, levelDB: step.db, duration: step.duration });
        const where = `seed ${seed}, step ${i}`;
        expect(mine?.kind ?? null, where).toBe(theirs.event ?? null);
        if (mine?.kind === 'speechEnded') expect(mine.duration, where).toBe(theirs.duration);
        expect(vad.isSpeaking, where).toBe(theirs.isSpeaking);
        expect(vad.noiseFloorDB, where).toBe(theirs.noiseFloorDB);
        // A Float in Swift: JSON carries its shortest form, so compare as 32-bit floats.
        expect(vad.meter, where).toBe(Math.fround(theirs.meter));
        if (mine) events++;
      }
      expect(events).toBeGreaterThan(6);
    }
  }, 60_000);

  it('measures levels like the Core', async () => {
    const samples = new Float32Array(480);
    for (let i = 0; i < samples.length; i++) samples[i] = 0.2 * Math.sin(i / 7) + 0.01 * Math.cos(i * 3);
    const theirs = (await core.call<{ value: number }>('vad.level', { samples })).value;
    expect(VoiceActivityDetector.level(samples)).toBeCloseTo(theirs, 6);
    expect(VoiceActivityDetector.level(new Float32Array(0))).toBe(-100);
  });

  it('counts Hangul exactly like the Core', async () => {
    for (const text of ['3D 공간 열어줘', 'hello', '', '안녕 Kyora', 'ㅋㅋㅋ', 'ᄀᄁ ok', 'café 커피 ☕', 'こんにちは 세계', '12345', 'Ⅻ Ⅳ', 'Ünïcödé 한글 😀', 'wake up kyora, 유튜브 열어']) {
      const theirs = (await core.call<{ value: number }>('hangul.ratio', { text })).value;
      expect(hangulRatio(text), text).toBe(theirs);
    }
  });
});

describe.skipIf(!available)('brain panel cloud', () => {
  it('samples the original geometry', async () => {
    const core = new KyoraCore(exe);
    await core.start();
    try {
      const r: any = await core.call('brain.cloud', {});
      // 5 cortex regions × 380, the granule layer 900 + 3 other cerebellar regions × 120, 22 others × 70.
      expect(r.systems.map((s: any) => s.name)).toEqual(['cerebellum', 'cortex', 'thalamus', 'basalGanglia', 'hippocampus', 'amygdala', 'hypothalamus', 'brainstem']);
      expect(r.count).toBe(5 * 380 + 900 + 3 * 120 + 22 * 70);
      expect(r.positions.byteLength).toBe(r.count * 12);
      expect(r.systemOf.byteLength).toBe(r.count);
      expect(r.totalNeurons).toBe('206158430208');
    } finally { await core.stop(); }
  });
});
