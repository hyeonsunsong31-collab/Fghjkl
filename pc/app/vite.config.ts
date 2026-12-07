import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';
import path from 'node:path';

// Renderer (HUD, overlays, 3D projection). Main and preload are bundled by scripts/build.mjs.
export default defineConfig({
  root: path.resolve(import.meta.dirname, 'src/renderer'),
  base: './',
  plugins: [react()],
  build: {
    outDir: path.resolve(import.meta.dirname, 'out/renderer'),
    emptyOutDir: true,
    target: 'chrome140',
    assetsInlineLimit: 0,
    rollupOptions: {
      input: {
        hud: path.resolve(import.meta.dirname, 'src/renderer/index.html'),
      },
    },
  },
});
