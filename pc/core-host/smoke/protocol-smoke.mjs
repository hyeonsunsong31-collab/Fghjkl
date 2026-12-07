// End-to-end smoke test of kyora-core over its stdio protocol.
//   node pc/core-host/smoke/protocol-smoke.mjs <path to kyora-core[.exe]>
import assert from 'node:assert/strict';
import { CoreClient } from '../tools/core-client.mjs';

const exe = process.argv[2];
const core = new CoreClient(exe);
const ready = await Promise.race([core.ready, new Promise((_, rej) => setTimeout(() => rej(new Error('no sys.ready: ' + core.stderr)), 20000))]);
assert.equal(ready.protocolVersion, 1);

const ping = await core.call('sys.ping');
assert.equal(ping.pong, true);

const g = await core.call('grammar.parse', { text: 'make three red cubes and clone it twice' });
assert.ok(g.commands.length >= 2, JSON.stringify(g));
assert.equal(g.commands[0].intent, 'createObject');

const ko = await core.call('grammar.parse', { text: '파란 구 만들어줘' });
assert.equal(ko.language, 'ko');
assert.equal(ko.commands[0].intent, 'createObject');

const wake = await core.call('wake.match', { text: 'wake up kyora open youtube' });
assert.ok(wake.value && wake.value.trailingCommand.includes('youtube'), JSON.stringify(wake));

const lang = await core.call('lang.detect', { text: '3D 공간 열어줘' });
assert.equal(lang.language, 'ko');

const persona = await core.call('persona.instructions', { language: 'en', deviceName: 'Windows PC' });
assert.ok(persona.value.length > 100);

const brain = await core.call('brain.create', {});
const decision = await core.call('brain.process', {
  h: brain.h,
  input: { text: 'what is the weather like', language: 'en', isVoice: false, grammarConfidence: 0, channels: [{ id: 'c1', kind: 'conversation', text: 'hello' }],
           body: { batteryLevel: 1, isCharging: true, thermalState: 0, lowPowerMode: false }, deepThinkAvailable: true },
});
assert.ok(['fastCommand', 'conversational', 'toolUse', 'clarify', 'deepThink'].includes(decision.action));
assert.ok(decision.cerebellar.maxTokens > 0);
const reward = await core.call('brain.feedback', { h: brain.h, outcome: { success: true, actualSeconds: 1.2, feedback: 'positive', controlViolations: 0, outputCharacters: 40 } });
assert.equal(typeof reward.reward, 'number');

const v = await core.call('output.verify', { text: 'yeah i have opened it', expected: 'en', toolsSucceeded: false, characterLimit: 300, forSpeech: true });
assert.ok(v.some((x) => x.kind === 'falseCompletionClaim'), JSON.stringify(v));

// Binary round trip: VoiceFX on a sine wave.
const n = 24000;
const sine = new Float32Array(n);
for (let i = 0; i < n; i++) sine[i] = 0.3 * Math.sin((2 * Math.PI * 220 * i) / 24000);
const fx = await core.call('fx.apply', { samples: sine, sampleRate: 24000 });
const out = new Float32Array(fx.samples.buffer.slice(fx.samples.byteOffset, fx.samples.byteOffset + fx.samples.byteLength));
assert.ok(out.length >= n, `fx length ${out.length}`);

const vad = await core.call('vad.create', {});
let started = false;
for (let i = 0; i < 20; i++) { const r = await core.call('vad.process', { h: vad.h, levelDB: -20, duration: 0.03 }); if (r.event === 'speechStarted') started = true; }
assert.ok(started, 'VAD should start on loud input');

// The lattice ticks inside the host and reports while the panel is visible.
await core.call('lattice.setMode', { h: brain.h, mode: { periodMs: 50, panelVisible: true, paused: false, panelCap: 60000, idleCap: 4000, synapsesPerSpike: 48, adaptiveTargetMs: 0,
  body: { batteryLevel: 1, isCharging: true, thermalState: 0, lowPowerMode: false } } });
await core.call('lattice.stimulate', { h: brain.h, ids: decision.activeNeurons });
const tick = await new Promise((resolve, reject) => { core.once('lattice.tick', resolve); setTimeout(() => reject(new Error('no lattice tick')), 5000); });
assert.equal(typeof tick.spikes, 'number');

// Unknown methods fail cleanly.
await assert.rejects(core.call('no.such.method'), /unknown method/);

// Persistence round trip.
import fs from 'node:fs'; import os from 'node:os'; import path from 'node:path';
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'kyora-brain-'));
await core.call('brain.save', { h: brain.h, directory: dir });
assert.ok(fs.existsSync(path.join(dir, 'brain.bin')));
const b2 = await core.call('brain.create', { directory: dir });
assert.equal(b2.loaded, true, JSON.stringify(b2));
const stats = await core.call('brain.stats', { h: b2.h });
assert.equal(stats.totalNeurons, '206158430208');

await core.close();
console.log('kyora-core protocol smoke test passed');
