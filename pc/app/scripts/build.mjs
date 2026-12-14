#!/usr/bin/env node
// Builds the Electron app into out/: main (CJS, Node), Kokoro's utility process (CJS), preload (CJS,
// sandboxed), renderer (Vite) with MediaPipe's WebAssembly runtime beside it.
//   node scripts/build.mjs [--watch]
import { build as esbuild } from 'esbuild';
import { build as viteBuild } from 'vite';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const out = path.join(root, 'out');
const pkg = JSON.parse(fs.readFileSync(path.join(root, 'package.json'), 'utf8'));

fs.mkdirSync(out, { recursive: true });

const common = {
  bundle: true,
  platform: 'node',
  target: 'node24',
  sourcemap: 'linked',
  logLevel: 'warning',
  define: { 'process.env.KYORA_VERSION': JSON.stringify(pkg.version) },
};

await esbuild({
  ...common,
  entryPoints: [path.join(root, 'src/main/main.ts')],
  outfile: path.join(out, 'main.cjs'),
  format: 'cjs',
  external: ['electron', 'onnxruntime-node'],
});

// Kokoro's network in Electron's utility process (src/main/voice/kokoroRunner.ts says why).
await esbuild({
  ...common,
  entryPoints: [path.join(root, 'src/main/voice/kokoroWorker.ts')],
  outfile: path.join(out, 'kokoroWorker.cjs'),
  format: 'cjs',
  external: ['electron', 'onnxruntime-node'],
});

// Reading text in pictures, also in a utility process (src/main/vision/OcrProcess.ts).
await esbuild({
  ...common,
  entryPoints: [path.join(root, 'src/main/vision/ocrWorker.ts')],
  outfile: path.join(out, 'ocrWorker.cjs'),
  format: 'cjs',
  external: ['electron', 'onnxruntime-node'],
});

// Drawing pictures for the video studio (SD-Turbo), in a utility process (src/main/image/ImageProcess.ts).
await esbuild({
  ...common,
  entryPoints: [path.join(root, 'src/main/image/imageWorker.ts')],
  outfile: path.join(out, 'imageWorker.cjs'),
  format: 'cjs',
  external: ['electron', 'onnxruntime-node'],
});

await esbuild({
  ...common,
  entryPoints: [path.join(root, 'src/preload/preload.ts')],
  outfile: path.join(out, 'preload.cjs'),
  format: 'cjs',
  external: ['electron'],
});

await viteBuild({ configFile: path.join(root, 'vite.config.ts'), logLevel: 'warn' });

// The camera's hand model runs in MediaPipe's WebAssembly runtime, which its page loads from the app's
// own files (kyora-app://renderer/mediapipe/…).
const mediapipe = path.join(root, 'node_modules', '@mediapipe', 'tasks-vision', 'wasm');
fs.mkdirSync(path.join(out, 'renderer', 'mediapipe'), { recursive: true });
for (const file of ['vision_wasm_internal.js', 'vision_wasm_internal.wasm']) {
  fs.copyFileSync(path.join(mediapipe, file), path.join(out, 'renderer', 'mediapipe', file));
}

fs.writeFileSync(path.join(out, 'package.json'), JSON.stringify({
  name: pkg.name,
  productName: pkg.productName,
  version: pkg.version,
  description: pkg.description,
  main: 'main.cjs',
}, null, 2) + '\n');

console.log(`built ${path.relative(process.cwd(), out)} (Kyora ${pkg.version})`);
