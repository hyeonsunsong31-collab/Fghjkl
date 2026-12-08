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

// Files sent with a message (attach.*): the Core reads text itself and names what the app reads.
const inbox = fs.mkdtempSync(path.join(os.tmpdir(), 'kyora-attach-'));
const notes = path.join(inbox, 'notes.txt');
fs.writeFileSync(notes, 'Meeting at 3 pm\nBring the slides\n');
const text = await core.call('attach.read', { path: notes, name: 'notes.txt' });
assert.equal(text.needs ?? null, null, JSON.stringify(text)); // Swift leaves nil fields out
assert.ok(text.content.text.includes('Meeting at 3 pm'), JSON.stringify(text));
assert.ok(/lines$/.test(text.content.summary), text.content.summary);
const png = path.join(inbox, 'photo.png');
fs.writeFileSync(png, Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52]));
assert.equal((await core.call('attach.read', { path: png })).needs, 'image');
const pdf = path.join(inbox, 'paper.pdf');
fs.writeFileSync(pdf, '%PDF-1.4\n%\u00e2\u00e3\n1 0 obj\n<<>>\nendobj\n');
assert.equal((await core.call('attach.read', { path: pdf })).needs, 'pdf');
const empty = path.join(inbox, 'empty.txt');
fs.writeFileSync(empty, '');
const nothing = await core.call('attach.read', { path: empty });
assert.equal(nothing.size, 0, JSON.stringify(nothing));
const route = await core.call('attach.route', { text: 'convert this to a zip', kinds: ['code'] });
assert.ok(['studio', 'conversation'].includes(route.value), JSON.stringify(route));
assert.ok((await core.call('attach.defaultRequest', { korean: true, count: 1 })).value.length > 0);
const described = await core.call('attach.describe', { files: [{ name: 'notes.txt', content: text.content }], question: 'what is this', korean: false });
assert.ok(described.value.startsWith("Here's what the file holds, sir."), described.value);
assert.ok(described.value.includes('Meeting at 3 pm'), described.value);

// What the camera or the screen shows (vision.*): the Core's sentences in both languages.
const scene = { source: 'camera', labels: [{ name: 'cup', confidence: 0.9 }], textLines: ['EXIT'], barcodes: [], faces: 1, people: 1,
  animals: [], hands: 1, fingers: 3, colors: ['red'], brightness: 0.6, date: Date.now() / 1000 - 978307200 };
const en = (await core.call('vision.sentence', { scene, korean: false })).value;
const kr = (await core.call('vision.sentence', { scene, korean: true })).value;
assert.ok(en.length > 0 && kr.length > 0 && en !== kr, `${en} / ${kr}`);
assert.ok((await core.call('vision.readOut', { scene, korean: false })).value.includes('EXIT'));
assert.ok((await core.call('vision.fingerAnswer', { scene, korean: false })).value.includes('3'));
assert.equal((await core.call('vision.isEmpty', { scene })).value, false);
assert.equal((await core.call('vision.colorName', { r: 1, g: 0, b: 0 })).value, 'red');
const p = (x, y) => ({ x, y });
// An open hand, palm towards the camera: every finger tip far above its knuckles.
const hand = { wrist: p(0.5, 0.9), thumb: { tip: p(0.3, 0.6), ip: p(0.35, 0.68), mp: p(0.4, 0.75) },
  fingers: [0.42, 0.48, 0.54, 0.6].map((x) => ({ tip: p(x, 0.3), pip: p(x, 0.5), mcp: p(x, 0.62) })) };
const counted = await core.call('vision.fingers', { hands: [hand] });
assert.equal(counted.perHand.length, 1);
assert.ok(counted.total >= 4 && counted.total <= 5, JSON.stringify(counted));

await core.close();
console.log('kyora-core protocol smoke test passed');
