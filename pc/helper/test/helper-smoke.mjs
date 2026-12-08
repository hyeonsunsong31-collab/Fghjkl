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
// Windows' own voice, if any is installed: a short sentence to PCM.
const voices = (await call('speech.voices')).result?.voices ?? [];
if (voices.length) {
  const r = await call('speech.synthesize', { text: 'Kyora at your service.', sampleRate: 24000 }, 30000);
  const bytes = r.result?.pcm16 ? Buffer.from(r.result.pcm16, 'base64').length : 0;
  console.log(`speech.synthesize: ${r.error ? 'ERROR ' + r.error : `${bytes} bytes of 16-bit PCM at ${r.result.sampleRate} Hz (${r.result.voice})`}`);
  if (r.error || bytes < 4800) failed++;
}
const unknown = await call('no.such.method');
if (!unknown.error) { console.log('unknown method did not fail'); failed++; }
proc.stdin.end();
const code = await new Promise((resolve) => { const t = setTimeout(() => { proc.kill(); resolve('killed'); }, 5000); proc.on('exit', (c) => { clearTimeout(t); resolve(c); }); });
console.log(`helper exited: ${code}`);
if (code !== 0) failed++;
process.exit(failed ? 1 : 0);
