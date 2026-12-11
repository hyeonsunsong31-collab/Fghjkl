// When an engine does not work on this PC, Kyora moves to the next one instead of staying silent:
// llama.cpp CUDA 12 → Vulkan → CPU (a GPU build that lists no GPU is passed over before it loads
// anything; one that keeps stopping while loading gives up after two tries), whisper GPU → CPU.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { EventEmitter } from 'node:events';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { parseDeviceList } from '../src/main/llm/LlamaServer';
import { gpuLine } from '../src/main/voice/WhisperServer';
import { readyOrNot } from '../src/main/support/serverReady';

describe('llama-server --list-devices', () => {
  it('reads the devices b13086 prints', () => {
    expect(parseDeviceList('Available devices:\n  (none)\n')).toEqual([]);
    expect(parseDeviceList('load_backend: loaded CUDA backend from C:\\Kyora\\ggml-cuda.dll\r\nAvailable devices:\r\n'
      + '  CUDA0: NVIDIA GeForce RTX 4060 Laptop GPU (8188 MiB, 7027 MiB free)\r\n')).toEqual([
      { name: 'CUDA0', description: 'NVIDIA GeForce RTX 4060 Laptop GPU', totalMiB: 8188, freeMiB: 7027 },
    ]);
    expect(parseDeviceList('  Vulkan0: AMD Radeon(TM) 780M (Graphics) (4096 MiB, 3900 MiB free)\n')).toBeNull();
    expect(parseDeviceList('Available devices:\n  Vulkan0: AMD Radeon(TM) 780M (4096 MiB, 3900 MiB free)\n  Vulkan1: NVIDIA GeForce RTX 4060 Laptop GPU (8188 MiB, 7600 MiB free)\n')!
      .map((d) => d.name)).toEqual(['Vulkan0', 'Vulkan1']);
  });
});

describe('whisper GPU lines', () => {
  it('tells the GPU in use from a GPU build that found none', () => {
    expect(gpuLine('whisper_backend_init_gpu: using CUDA0 backend')).toBe('CUDA0');
    expect(gpuLine('whisper_backend_init_gpu: no GPU found')).toBeNull();
    expect(gpuLine('whisper_model_load: n_vocab = 51866')).toBeUndefined();
  });
});

class FakeServer extends EventEmitter {
  ready = false;
  retrying = false;
  starting: Promise<void> | undefined;
  begin(outcome: 'ready' | 'fail', afterMs: number) {
    this.retrying = false;
    this.starting = new Promise<void>((resolve, reject) => setTimeout(() => {
      if (outcome === 'ready') { this.ready = true; resolve(); } else reject(new Error('stopped while loading'));
    }, afterMs));
    this.emit('launch');
  }
}

describe('waiting for a server that restarts', () => {
  it('follows a restart after a crash while loading', async () => {
    const s = new FakeServer();
    s.begin('fail', 20);
    s.starting!.catch(() => { s.retrying = true; setTimeout(() => s.begin('ready', 20), 50); });
    expect(await readyOrNot(s, 5000)).toBe(true);
  });

  it('stops waiting when nothing will start it again', async () => {
    const s = new FakeServer();
    s.begin('fail', 20);
    s.starting!.catch(() => {});
    expect(await readyOrNot(s, 5000)).toBe(false);
  });

  it('gives up at the deadline', async () => {
    const s = new FakeServer();
    s.begin('ready', 2000);
    const began = Date.now();
    expect(await readyOrNot(s, 200)).toBe(false);
    expect(Date.now() - began).toBeLessThan(1500);
  });
});

// The whole chain with stand-in programs: nvidia-smi answers, the CUDA build lists no GPU, the
// Vulkan build lists one but stops while loading, the CPU build serves.
describe.skipIf(process.platform === 'win32')('engine fallback', () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'kyora-engines-'));
  const fakeBin = path.join(home, 'fake-bin');
  const savedPath = process.env.PATH;

  function program(file: string, source: string) {
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, source, { mode: 0o755 });
  }

  const help = `#!/bin/sh
if [ "$1" = "--help" ]; then printf -- '--list-devices  print list of available devices and exit\\n-ngl, --gpu-layers N\\n--fit [on|off]\\n'; exit 0; fi
`;

  beforeAll(() => {
    process.env.KYORA_PROGRAM = home;
    process.env.KYORA_DATA = path.join(home, 'data');
    process.env.KYORA_QUIET = '1';
    process.env.PATH = `${fakeBin}${path.delimiter}${savedPath}`;
    program(path.join(fakeBin, 'nvidia-smi'), '#!/bin/sh\necho "GPU 0: NVIDIA GeForce RTX 4060 Laptop GPU (UUID: GPU-0)"\n');
    program(path.join(home, 'bin', 'llama', 'cuda12', 'llama-server'), `${help}
if [ "$1" = "--list-devices" ]; then printf 'Available devices:\\n  (none)\\n'; exit 0; fi
exit 1
`);
    program(path.join(home, 'bin', 'llama', 'vulkan', 'llama-server'), `${help}
if [ "$1" = "--list-devices" ]; then printf 'Available devices:\\n  Vulkan0: NVIDIA GeForce RTX 4060 Laptop GPU (8188 MiB, 7600 MiB free)\\n'; exit 0; fi
echo "ggml_vulkan: device lost" >&2
exit 3
`);
    program(path.join(home, 'bin', 'llama', 'cpu', 'llama-server'), `#!${process.execPath}
const args = process.argv.slice(2);
if (args[0] === '--help') { console.log('--list-devices\\n-ngl, --gpu-layers N'); process.exit(0); }
if (args[0] === '--list-devices') { console.log('Available devices:\\n  (none)'); process.exit(0); }
const port = Number(args[args.indexOf('--port') + 1]);
require('node:http').createServer((req, res) => { res.writeHead(200, { 'content-type': 'application/json' }); res.end('{"status":"ok"}'); }).listen(port, '127.0.0.1');
`);
    fs.mkdirSync(path.join(home, 'models', 'llm'), { recursive: true });
    fs.writeFileSync(path.join(home, 'models', 'llm', 'Qwen3.5-9B-Q4_K_S.gguf'), 'GGUF');
  });

  afterAll(() => {
    process.env.PATH = savedPath;
    fs.rmSync(home, { recursive: true, force: true });
  });

  it('moves from CUDA 12 past Vulkan to the CPU and keeps the waiting request', async () => {
    const { ModelManager } = await import('../src/main/runtime/ModelManager');
    const runtime = new ModelManager();
    try {
      await runtime.start();
      expect(runtime.backend).toBe('Vulkan'); // CUDA was passed over before loading anything
      expect([...runtime.engineFailures.values()]).toEqual(['its CUDA 12 build finds no GPU (no devices)']);
      // A request waiting from the start follows the restart and the switch to the CPU build.
      expect(await runtime.llama.whenReady(30_000)).toBe(true);
      expect(runtime.backend).toBe('CPU');
      expect(runtime.llama.currentConfig?.binary).toBe(path.join(home, 'bin', 'llama', 'cpu', 'llama-server'));
      expect(runtime.llama.currentConfig?.gpuLayers).toBe(0);
      const failures = [...runtime.engineFailures.entries()].map(([binary, why]) => `${path.basename(path.dirname(binary))}: ${why}`);
      expect(failures).toEqual(['cuda12: its CUDA 12 build finds no GPU (no devices)', 'vulkan: it stopped twice while loading (exit 3)']);
    } finally {
      await runtime.stop();
    }
  }, 60_000);
});
