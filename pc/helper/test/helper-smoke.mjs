#!/usr/bin/env node
// Protocol test for KyoraDesktop.exe: starts it, asks every read-only question, prints the answers.
//   node pc/helper/test/helper-smoke.mjs path\to\KyoraDesktop.exe
// Fails when the helper does not start, does not answer, or a method that must work everywhere fails.
import { spawn } from 'node:child_process';

const exe = process.argv[2];
if (!exe) { console.error('usage: helper-smoke.mjs <KyoraDesktop.exe>'); process.exit(2); }

const proc = spawn(exe, ['--serve'], { stdio: ['pipe', 'pipe', 'pipe'], windowsHide: true });
proc.stderr.on('data', (d) => process.stderr.write(`[helper] ${d}`));
let buffer = '';
const pending = new Map();
let next = 1;
proc.stdout.setEncoding('utf8');
proc.stdout.on('data', (d) => {
  buffer += d;
  let nl;
  while ((nl = buffer.indexOf('\n')) >= 0) {
    const line = buffer.slice(0, nl).trim();
    buffer = buffer.slice(nl + 1);
    if (!line) continue;
    const msg = JSON.parse(line);
    if (msg.event) { console.log(`event ${msg.event}: ${JSON.stringify(msg.data)}`); continue; }
    const p = pending.get(msg.id);
    if (p) { pending.delete(msg.id); p(msg); }
  }
});

function call(method, params = {}, timeout = 15000) {
  return new Promise((resolve) => {
    const id = next++;
    const timer = setTimeout(() => { pending.delete(id); resolve({ id, error: 'timeout' }); }, timeout);
    pending.set(id, (msg) => { clearTimeout(timer); resolve(msg); });
    proc.stdin.write(JSON.stringify({ id, method, params }) + '\n');
  });
}

const must = ['ping', 'power.status', 'desktop.info', 'speech.voices', 'fullscreen.watch', 'clipboard.files'];
const may = ['volume.get', 'brightness.get'];
let failed = 0;
for (const method of [...must, ...may]) {
  const r = await call(method, method === 'fullscreen.watch' ? { pid: process.pid } : {});
  const text = r.error ? `ERROR ${r.error}` : JSON.stringify(r.result);
  console.log(`${method}: ${text.length > 400 ? text.slice(0, 400) + '…' : text}`);
  if (r.error && must.includes(method)) failed++;
}
// Which points show the desktop: one answer per point, true or false (a window may cover any of them).
{
  const r = await call('desktop.visibleAt', { hwnd: '0', points: [{ x: 10, y: 10 }, { x: 500, y: 300 }, { x: -5000, y: -5000 }] });
  console.log(`desktop.visibleAt: ${r.error ? `ERROR ${r.error}` : JSON.stringify(r.result)}`);
  const v = r.result?.visible;
  if (r.error || !Array.isArray(v) || v.length !== 3 || v.some((b) => typeof b !== 'boolean') || v[2] !== false) failed++;
}
// Windows' own voices, if any is installed: a sentence to PCM, then the same sentence 15% lower (the
// pitch Kyora asks for), with the voice's median pitch measured by autocorrelation.
function pcm(r) { const b = Buffer.from(r.result?.pcm16 ?? '', 'base64'); return new Int16Array(b.buffer, b.byteOffset, b.length >> 1); }
function medianPitch(samples, rate) {
  const frame = Math.round(rate * 0.04), found = [];
  for (let start = 0; start + frame * 2 < samples.length; start += frame) {
    let energy = 0;
    for (let i = 0; i < frame; i++) energy += samples[start + i] ** 2;
    if (Math.sqrt(energy / frame) < 800) continue;   // silence between words
    let best = 0, bestLag = 0;
    for (let lag = Math.round(rate / 400); lag <= Math.round(rate / 70); lag++) {
      let c = 0, a = 0, b = 0;
      for (let i = 0; i < frame; i++) { const x = samples[start + i], y = samples[start + i + lag]; c += x * y; a += x * x; b += y * y; }
      const r = c / Math.sqrt(a * b || 1);
      if (r > best) { best = r; bestLag = lag; }
    }
    if (best > 0.6) found.push(rate / bestLag);
  }
  found.sort((x, y) => x - y);
  return found.length ? found[found.length >> 1] : 0;
}
const voices = (await call('speech.voices')).result?.voices ?? [];
for (const v of voices.slice(0, 4)) {
  const plain = await call('speech.synthesize', { text: 'Kyora at your service. Every system is ready.', voice: v.name, sampleRate: 24000 }, 30000);
  const lower = await call('speech.synthesize', { text: 'Kyora at your service. Every system is ready.', voice: v.name, sampleRate: 24000, pitch: 0.85, rate: -1 }, 30000);
  if (plain.error || lower.error) { console.log(`speech.synthesize (${v.name}): ERROR ${plain.error ?? lower.error}`); failed++; continue; }
  const a = pcm(plain), b = pcm(lower);
  const fa = medianPitch(a, 24000), fb = medianPitch(b, 24000);
  console.log(`speech.synthesize (${v.name}, ${v.culture}, ${v.gender}): ${a.length * 2} bytes; pitch ${fa.toFixed(0)} Hz → ${fb.toFixed(0)} Hz at 0.85 (SSML ${lower.result.pitched ? 'taken' : 'refused'}); rate -1 ${(b.length / a.length).toFixed(2)}× as long`);
  if (a.length < 4800 || b.length < 4800) failed++;
  if (!lower.result.pitched || !(fb < fa * 0.95)) console.log(`::warning::${v.name} did not lower its pitch`);
}
const unknown = await call('no.such.method');
if (!unknown.error) { console.log('unknown method did not fail'); failed++; }
proc.stdin.end();
const code = await new Promise((resolve) => { const t = setTimeout(() => { proc.kill(); resolve('killed'); }, 5000); proc.on('exit', (c) => { clearTimeout(t); resolve(c); }); });
console.log(`helper exited: ${code}`);
if (code !== 0) failed++;
process.exit(failed ? 1 : 0);
