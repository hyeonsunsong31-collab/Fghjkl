// The first-boot download against a local server: files land in place with their hashes checked, a
// cut connection resumes with a range request, a dead mirror is skipped, a wrong file is refused,
// archives unpack their program folder, and what is in place is not fetched again.
import crypto from 'node:crypto';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { FirstBoot, type Manifest, type ManifestItem } from '../src/main/setup/FirstBoot';

const sha = (b: Buffer) => crypto.createHash('sha256').update(b).digest('hex');
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'kyora-firstboot-'));
const files = new Map<string, Buffer>();
const seen: { path: string; range?: string }[] = [];
let cutOnce = new Set<string>();
let server: http.Server;
let base = '';

function blob(n: number, seed: number): Buffer {
  const b = Buffer.alloc(n);
  let s = seed;
  for (let i = 0; i < n; i++) { s = (s * 1103515245 + 12345) >>> 0; b[i] = s >>> 24; }
  return b;
}

beforeAll(async () => {
  files.set('/model.bin', blob(3_000_000, 1));
  files.set('/voice.json', Buffer.from(JSON.stringify({ embedding: Array.from({ length: 256 }, (_, i) => i / 256) })));
  // A release archive: the program sits in a folder inside, next to a DLL.
  const src = path.join(tmp, 'zipsrc', 'build', 'bin');
  fs.mkdirSync(src, { recursive: true });
  fs.writeFileSync(path.join(src, 'llama-server.exe'), 'MZ fake server');
  fs.writeFileSync(path.join(src, 'ggml.dll'), 'MZ fake dll');
  execFileSync('zip', ['-qr', path.join(tmp, 'engine.zip'), 'build'], { cwd: path.join(tmp, 'zipsrc') });
  files.set('/engine.zip', fs.readFileSync(path.join(tmp, 'engine.zip')));

  server = http.createServer((req, res) => {
    const url = req.url ?? '';
    seen.push({ path: url, range: req.headers.range });
    const body = files.get(url.replace(/^\/mirror/, ''));
    if (!body || url.startsWith('/dead')) { res.writeHead(404); res.end(); return; }
    let start = 0;
    const m = /bytes=(\d+)-/.exec(req.headers.range ?? '');
    if (m) start = Number(m[1]);
    const chunk = body.subarray(start);
    res.writeHead(m ? 206 : 200, { 'content-length': chunk.length, ...(m ? { 'content-range': `bytes ${start}-${body.length - 1}/${body.length}` } : {}) });
    if (cutOnce.has(url)) {
      // Half of it, then the connection drops.
      cutOnce.delete(url);
      res.write(chunk.subarray(0, Math.floor(chunk.length / 2)), () => res.destroy());
      return;
    }
    res.end(chunk);
  });
  await new Promise<void>((r) => server.listen(0, '127.0.0.1', () => r()));
  base = `http://127.0.0.1:${(server.address() as any).port}`;
});

afterAll(() => {
  server?.close();
  fs.rmSync(tmp, { recursive: true, force: true });
});

function item(id: string, file: string, dest: string, extra: Partial<ManifestItem> = {}): ManifestItem {
  const body = files.get(file)!;
  return { id, row: id, when: 'always', label: id, urls: [`${base}${file}`], size: body.length, sha256: sha(body), dest, ...extra };
}

describe('first-boot download', () => {
  it('fetches what is missing, resumes a cut download, skips a dead mirror, unpacks archives', async () => {
    const root = path.join(tmp, 'root1');
    const manifest: Manifest = {
      version: 1,
      rows: { kokoro: { label: 'Kokoro voice', labelKo: '음성' } },
      items: [
        item('engine', '/engine.zip', 'bin/llama/cuda12', { when: 'nvidia', archive: 'zip', expect: 'llama-server.exe', inside: 'build/bin' }),
        item('spare', '/engine.zip', 'bin/llama/cpu', { archive: 'zip', expect: 'llama-server.exe', inside: 'build/bin' }),
        { ...item('model', '/model.bin', 'models/llm/model.gguf'), urls: [`${base}/dead/model.bin`, `${base}/mirror/model.bin`] },
        item('voice', '/voice.json', 'models/Kokoro/voices/bf_emma.json', { row: 'kokoro' }),
      ],
    };
    cutOnce = new Set(['/mirror/model.bin']);
    const states: string[] = [];
    const installed: string[] = [];
    const boot = new FirstBoot({
      manifest, root, nvidia: async () => true, stallMs: 5000,
      onState: (s) => states.push(s.items.map((i) => `${i.id}:${i.state}`).join(',')),
      onInstalled: (i) => { installed.push(i.id); },
    });
    const preview = await boot.preview();
    expect(preview.done).toBe(false);
    // With an NVIDIA GPU the CPU engine is a spare: it comes last.
    expect((await boot.needed()).map((i) => i.id)).toEqual(['engine', 'model', 'voice', 'spare']);
    expect(preview.items.find((i) => i.id === 'kokoro')?.labelKo).toBe('음성');

    expect(await boot.run()).toBe(true);
    expect(installed).toEqual(['engine', 'model', 'voice', 'spare']);
    expect(fs.readFileSync(path.join(root, 'bin/llama/cuda12/llama-server.exe'), 'utf8')).toBe('MZ fake server');
    expect(fs.existsSync(path.join(root, 'bin/llama/cuda12/ggml.dll'))).toBe(true);
    expect(fs.readFileSync(path.join(root, 'models/llm/model.gguf')).equals(files.get('/model.bin')!)).toBe(true);
    expect(fs.existsSync(path.join(root, 'downloads/model.part'))).toBe(false);
    // The dead address was tried, then the mirror twice: the second time from where it broke off.
    const tries = seen.filter((s) => s.path.endsWith('model.bin'));
    expect(tries[0].path).toBe('/dead/model.bin');
    const resumed = tries.filter((s) => s.path === '/mirror/model.bin');
    expect(resumed.length).toBe(2);
    expect(resumed[1].range).toMatch(/^bytes=\d+-$/);
    expect(Number(/\d+/.exec(resumed[1].range!)![0])).toBeGreaterThan(0);
    expect(boot.state.done).toBe(true);
    expect(states.some((s) => s.includes('downloading'))).toBe(true);

    // A new start: everything is in place, nothing is fetched.
    const again = new FirstBoot({ manifest, root, nvidia: async () => true });
    expect(await again.needed()).toEqual([]);
    expect((await again.preview()).done).toBe(true);
  }, 60_000);

  it('refuses a file whose hash is wrong and still installs the rest', async () => {
    const root = path.join(tmp, 'root2');
    const manifest: Manifest = {
      version: 1,
      items: [
        { ...item('bad', '/model.bin', 'models/x.bin'), sha256: '0'.repeat(64) },
        item('voice', '/voice.json', 'models/Kokoro/voices/bf_emma.json'),
      ],
    };
    const boot = new FirstBoot({ manifest, root, nvidia: async () => false });
    expect(await boot.run()).toBe(false);
    expect(boot.state.error).toMatch(/failed/);
    expect(boot.state.items.find((i) => i.id === 'bad')?.state).toBe('failed');
    expect(boot.state.items.find((i) => i.id === 'bad')?.error).toMatch(/SHA-256/);
    expect(fs.existsSync(path.join(root, 'models/x.bin'))).toBe(false);
    expect(fs.existsSync(path.join(root, 'models/Kokoro/voices/bf_emma.json'))).toBe(true);
  }, 60_000);

  it('checks a file that is already there instead of fetching it, and skips NVIDIA-only files elsewhere', async () => {
    const root = path.join(tmp, 'root3');
    const model = path.join(root, 'models/llm/model.gguf');
    fs.mkdirSync(path.dirname(model), { recursive: true });
    fs.writeFileSync(model, files.get('/model.bin')!);
    const before = seen.length;
    const manifest: Manifest = {
      version: 1,
      items: [
        item('model', '/model.bin', 'models/llm/model.gguf'),
        item('engine', '/engine.zip', 'bin/llama/cuda12', { when: 'nvidia', archive: 'zip', expect: 'llama-server.exe', inside: 'build/bin' }),
      ],
    };
    const boot = new FirstBoot({ manifest, root, nvidia: async () => false });
    expect((await boot.needed()).map((i) => i.id)).toEqual(['model']);
    expect(await boot.run()).toBe(true);
    expect(seen.length).toBe(before);
    expect(fs.existsSync(path.join(root, 'bin/llama/cuda12'))).toBe(false);
  });

  it('leaves on-demand rows out of the first boot and fetches one when asked, with its progress', async () => {
    const root = path.join(tmp, 'root5');
    const manifest: Manifest = {
      version: 1,
      items: [
        item('voice', '/voice.json', 'models/voice.json'),
        { ...item('unet', '/model.bin', 'models/sd-turbo/unet.onnx'), row: 'image', when: 'ondemand' },
        { ...item('tok', '/voice.json', 'models/sd-turbo/tokenizer.json'), row: 'image', when: 'ondemand' },
      ],
    };
    const boot = new FirstBoot({ manifest, root, nvidia: async () => false });
    expect((await boot.needed()).map((i) => i.id)).toEqual(['voice']);
    expect(await boot.run()).toBe(true);
    expect(fs.existsSync(path.join(root, 'models/sd-turbo/unet.onnx'))).toBe(false);
    expect(boot.rowInstalled('image')).toBe(false);
    expect(boot.rowMissing('image')).toBe(files.get('/model.bin')!.length + files.get('/voice.json')!.length);
    cutOnce = new Set([`/model.bin`]);
    const progress: { received: number; total: number; state: string }[] = [];
    expect(await boot.fetchRow('image', (p) => progress.push(p))).toBe(true);
    expect(fs.readFileSync(path.join(root, 'models/sd-turbo/unet.onnx')).equals(files.get('/model.bin')!)).toBe(true);
    expect(boot.rowInstalled('image')).toBe(true);
    const last = progress.at(-1)!;
    expect(last.state).toBe('done');
    expect(last.received).toBe(last.total);
    // In place: asked again, nothing is fetched.
    const before = seen.length;
    expect(await boot.fetchRow('image')).toBe(true);
    expect(seen.length).toBe(before);
  });

  it('stops before starting when the disk is too small', async () => {
    const root = path.join(tmp, 'root4');
    const boot = new FirstBoot({
      manifest: { version: 1, items: [item('model', '/model.bin', 'models/m.bin')] },
      root, nvidia: async () => false, freeBytes: () => 1000,
    });
    expect(await boot.run()).toBe(false);
    expect(boot.state.error).toMatch(/disk space/);
    expect(fs.existsSync(path.join(root, 'models/m.bin'))).toBe(false);
  });
});
