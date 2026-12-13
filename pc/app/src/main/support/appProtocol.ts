// kyora-app:// — the address Kyora's own pages read their larger files from. The pages are files on
// disk (file://), and a page cannot fetch() a file:// address; the camera's hand model (its WebAssembly
// runtime and its model file), the 3D text's font and the video studio's videos are fetched. So the
// app serves them itself:
//   kyora-app://renderer/<path>   the app's page files (out/renderer)
//   kyora-app://models/<path>     downloaded models, the camera's only (models/mediapipe/…)
//   kyora-app://videos/<name>     finished videos, their thumbnails and subtitles (Documents\Kyora\Videos)
// Nothing outside those folders is served, and nothing else can be loaded into Kyora's windows.
import { protocol } from 'electron';
import fs from 'node:fs';
import path from 'node:path';
import { Readable } from 'node:stream';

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
  '.mp4': 'video/mp4', '.srt': 'text/plain; charset=utf-8',
};

export interface AppFolders { renderer: string; models: string; videos?: () => string }

/** The file a kyora-app:// address names, or null when it names nothing Kyora serves. */
export function appFile(url: string, rendererDir: string, modelsDir: string, videosDir?: string): string | null {
  let u: URL;
  try { u = new URL(url); } catch { return null; }
  if (u.protocol !== `${APP_SCHEME}:`) return null;
  let rel: string;
  try { rel = decodeURIComponent(u.pathname).replace(/^\/+/, ''); } catch { return null; }
  if (!rel || rel.includes('\0')) return null;
  let base: string;
  if (u.hostname === 'renderer') base = rendererDir;
  else if (u.hostname === 'models' && /^mediapipe\//.test(rel)) base = modelsDir;
  else if (u.hostname === 'videos' && videosDir && !rel.includes('/') && /\.(mp4|jpg|srt)$/i.test(rel)) base = videosDir;
  else return null;
  const root = path.resolve(base);
  const file = path.resolve(root, rel);
  return file.startsWith(root + path.sep) ? file : null;
}

/** "bytes=a-b" → the inclusive range inside a file of `size` bytes (null: the whole file or none valid). */
export function byteRange(header: string | null, size: number): { start: number; end: number } | null {
  const m = header ? /^bytes=(\d*)-(\d*)$/.exec(header.trim()) : null;
  if (!m || size <= 0) return null;
  let start: number;
  let end: number;
  if (m[1] === '' && m[2] !== '') {
    const suffix = Number(m[2]);
    start = Math.max(0, size - suffix);
    end = size - 1;
  } else {
    start = Number(m[1]);
    end = m[2] === '' ? size - 1 : Math.min(Number(m[2]), size - 1);
  }
  if (!Number.isFinite(start) || !Number.isFinite(end) || start > end || start >= size) return null;
  return { start, end };
}

const headers = (file: string, extra: Record<string, string> = {}) => ({
  'content-type': TYPES[path.extname(file).toLowerCase()] ?? 'application/octet-stream',
  // The pages are file:// (an opaque origin): their fetches are cross-origin.
  'access-control-allow-origin': '*',
  'cache-control': 'no-cache',
  ...extra,
});

/** Serve kyora-app:// (once the app is ready). */
export function serveAppScheme(rendererDir: string, modelsDir: string, videosDir?: () => string) {
  protocol.handle(APP_SCHEME, async (request) => {
    const file = appFile(request.url, rendererDir, modelsDir, videosDir?.());
    if (!file) return new Response('Not found', { status: 404 });
    try {
      if (path.extname(file).toLowerCase() === '.mp4') {
        // Videos play from where the player seeks: answered a range at a time.
        const size = (await fs.promises.stat(file)).size;
        const range = byteRange(request.headers.get('range'), size);
        const start = range?.start ?? 0;
        const end = range?.end ?? size - 1;
        const body = Readable.toWeb(fs.createReadStream(file, { start, end })) as unknown as ReadableStream<Uint8Array>;
        return new Response(body, {
          status: range ? 206 : 200,
          headers: headers(file, {
            'accept-ranges': 'bytes', 'content-length': String(end - start + 1),
            ...(range ? { 'content-range': `bytes ${start}-${end}/${size}` } : {}),
          }),
        });
      }
      const data = await fs.promises.readFile(file);
      return new Response(new Uint8Array(data), { headers: headers(file) });
    } catch {
      return new Response('Not found', { status: 404 });
    }
  });
}
