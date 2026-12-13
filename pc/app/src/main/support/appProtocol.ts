// kyora-app:// — the address Kyora's own pages read their larger files from. The pages are files on
// disk (file://), and a page cannot fetch() a file:// address; the camera's hand model (its WebAssembly
// runtime and its model file) and the 3D text's font are fetched. So the app serves them itself:
//   kyora-app://renderer/<path>   the app's page files (out/renderer)
//   kyora-app://models/<path>     downloaded models, the camera's only (models/mediapipe/…)
// Nothing outside those two folders is served, and nothing else can be loaded into Kyora's windows.
import { protocol } from 'electron';
import fs from 'node:fs';
import path from 'node:path';

export const APP_SCHEME = 'kyora-app';

/** Before the app is ready: a standard, secure scheme the pages can fetch from. */
export function registerAppScheme() {
  protocol.registerSchemesAsPrivileged([{
    scheme: APP_SCHEME,
    privileges: { standard: true, secure: true, supportFetchAPI: true, corsEnabled: true, stream: true },
  }]);
}

const TYPES: Record<string, string> = {
  '.wasm': 'application/wasm', '.js': 'text/javascript', '.mjs': 'text/javascript', '.json': 'application/json',
  '.otf': 'font/otf', '.ttf': 'font/ttf', '.woff2': 'font/woff2', '.png': 'image/png', '.jpg': 'image/jpeg',
};

/** The file a kyora-app:// address names, or null when it names nothing Kyora serves. */
export function appFile(url: string, rendererDir: string, modelsDir: string): string | null {
  let u: URL;
  try { u = new URL(url); } catch { return null; }
  if (u.protocol !== `${APP_SCHEME}:`) return null;
  let rel: string;
  try { rel = decodeURIComponent(u.pathname).replace(/^\/+/, ''); } catch { return null; }
  if (!rel || rel.includes('\0')) return null;
  let base: string;
  if (u.hostname === 'renderer') base = rendererDir;
  else if (u.hostname === 'models' && /^mediapipe\//.test(rel)) base = modelsDir;
  else return null;
  const root = path.resolve(base);
  const file = path.resolve(root, rel);
  return file.startsWith(root + path.sep) ? file : null;
}

/** Serve kyora-app:// (once the app is ready). */
export function serveAppScheme(rendererDir: string, modelsDir: string) {
  protocol.handle(APP_SCHEME, async (request) => {
    const file = appFile(request.url, rendererDir, modelsDir);
    if (!file) return new Response('Not found', { status: 404 });
    try {
      const data = await fs.promises.readFile(file);
      return new Response(new Uint8Array(data), {
        headers: {
          'content-type': TYPES[path.extname(file).toLowerCase()] ?? 'application/octet-stream',
          // The pages are file:// (an opaque origin): their fetches are cross-origin.
          'access-control-allow-origin': '*',
          'cache-control': 'no-cache',
        },
      });
    } catch {
      return new Response('Not found', { status: 404 });
    }
  });
}
