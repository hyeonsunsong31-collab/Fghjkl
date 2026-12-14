// What the voice path sends kyora-core, as the controller builds it, must decode in the core. A list
// where the core reads one text (spokenRecently) made every voice-gate call fail, and nothing spoken
// ever reached Kyora; these calls run the real core with the shapes the TypeScript types allow.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { KyoraCore } from '../src/main/core/KyoraCore';
import { CoreAPI, type AddresseeContext, type GateContext } from '../src/main/core/CoreAPI';
import { isJustTheName } from '../src/main/voice/AssistantName';

const here = path.dirname(fileURLToPath(import.meta.url));
const exe = process.env.KYORA_CORE
  ?? path.resolve(here, '../../core-host/.stage/.build/release', process.platform === 'win32' ? 'kyora-core.exe' : 'kyora-core');

describe.skipIf(!fs.existsSync(exe))('voice path ↔ kyora-core', () => {
  const core = new KyoraCore(exe);
  const api = new CoreAPI(core);
  beforeAll(async () => { await core.start(); }, 30_000);
  afterAll(async () => { await core.stop(); });

  // As JarvisController.voiceContext() builds it.
  const gate = (over: Partial<GateContext> = {}): GateContext => ({
    jarvisSpeaking: false, secondsSinceSpeechEnded: 1e6, spokenRecently: ['Kyora at your service, sir.', 'How may I help?'].join(' '),
    typing: false, pushToTalk: false, secondsSinceLastUtterance: 1e6, lastUtterance: '', userInterrupted: false, ...over,
  });

  it('the voice gate takes the controller\'s context and accepts plain speech', async () => {
    expect(await api.gateUtterance('What time is it?', 0.9, gate())).toEqual({ accept: true });
    expect(await api.gateUtterance('지금 몇 시야?', 0.9, gate())).toEqual({ accept: true });
    expect(await api.gateUtterance('Kyora, what time is it?', 0.9, gate({ typing: true }))).toEqual({ accept: true });
    expect((await api.gateUtterance('What time is it?', 0.9, gate({ typing: true }))).accept).toBe(false);
    // Kyora hearing itself.
    const echo = await api.gateUtterance('How may I help', 0.9, gate({ jarvisSpeaking: true }));
    expect(echo.accept).toBe(false);
  });

  it('barge-in takes the same context', async () => {
    expect(await api.bargeIn('stop', gate({ jarvisSpeaking: true }))).toBe(true);
    expect(await api.bargeIn('How may I help', gate({ jarvisSpeaking: true }))).toBe(false);
  });

  it('the addressee judge takes the full context and hears its name', async () => {
    const h = (await api.call<{ h: string }>('addressee.create', {})).h;
    const context: AddresseeContext & Record<string, unknown> = {
      jarvisSpeaking: false, secondsSinceJarvisSpoke: 1e6, lastJarvisReply: 'Good day, sir. How may I help?', jarvisAskedQuestion: true,
      pendingConfirmation: false, lastDirected: undefined, secondsSinceLastDirected: undefined, secondsSinceWake: 999, mediaPlaying: false,
      voiceMatch: null, otherVoiceRecently: false, recentlyForOthers: 0, onCall: false, knownNames: [], attention: 'unknown',
    };
    const named = await api.call<{ directed: boolean; namedJarvis: boolean }>('addressee.judge', { h, text: 'Kyora, what time is it?', context });
    expect(named.directed).toBe(true);
    expect(named.namedJarvis).toBe(true);
    const korean = await api.call<{ directed: boolean; namedJarvis: boolean }>('addressee.judge', { h, text: '쿄라야, 오늘 날씨 어때?', context });
    expect(korean.namedJarvis).toBe(true);
    const plain = await api.call<{ directed: boolean }>('addressee.judge', { h, text: 'What time is it?', context });
    expect(plain.directed).toBe(true);
    // (The core leaves an empty answer out: no value at all.)
    expect((await api.call<{ value?: unknown }>('addressee.correction', { text: 'What time is it?' })).value ?? null).toBeNull();
  });

  it('the voice of an utterance, the voice profile and learning from corrections', async () => {
    const n = 16_000 * 1.5;
    const voiced = new Float32Array(n);
    for (let i = 0; i < n; i++) { const t = i / 16_000; voiced[i] = 0.1 * (0.6 + 0.4 * Math.sin(2 * Math.PI * 4 * t)) * (Math.sin(2 * Math.PI * 170 * t) + 0.5 * Math.sin(2 * Math.PI * 340 * t)); }
    const features = await api.voiceFeatures(voiced);
    expect(features).toBeTruthy();
    const p = (await api.call<{ h: string }>('voiceProfile.create', {})).h;
    const added = await api.call<{ profile: { count: number }; isReady: boolean }>('voiceProfile.add', { h: p, features });
    expect(added.profile.count).toBe(1);
    await api.call('voiceProfile.similarity', { h: p, features });
    expect(typeof (await api.call<{ value: boolean }>('voiceProfile.differentSpeakers', { h: p, a: features, b: features })).value).toBe('boolean');
    await api.call('voiceProfile.state', { h: p });
    const h = (await api.call<{ h: string }>('addressee.create', { mode: 'smart' })).h;
    const state = await api.call<any>('addressee.setMode', { h, mode: 'nameOnly' });
    expect(state.mode).toBe('nameOnly');
    await api.call('addressee.learn', { h, features: { request: 1, question: 1 }, directed: true, text: 'What time is it?' });
    expect((await api.call<any>('addressee.state', { h })).corrections).toBeGreaterThanOrEqual(1);
  });

  it('the name alone, and the name in front of a command', async () => {
    const name = (w: string) => api.isAssistantName(w);
    expect(await isJustTheName('Kyora?', name)).toBe(true);
    expect(await isJustTheName('Hey Kiora!', name)).toBe(true);
    expect(await isJustTheName('쿄라야', name)).toBe(true);
    expect(await isJustTheName('Korea', name)).toBe(false);
    expect(await isJustTheName('Kyora, open YouTube', name)).toBe(false);
    expect((await api.matchNamePrefix('Kyora, open YouTube'))?.trailingCommand).toBe('open YouTube');
    expect((await api.matchNamePrefix('Kyora!')) ?? null).toBeNull();
    expect((await api.wakeMatch('wake up Kyora'))?.trailingCommand).toBe('');
  });
});
