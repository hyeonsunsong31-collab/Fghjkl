// A tiny static web server for the studio's web products (Studio/LocalWebServer.swift), so a phone,
// laptop or TV on the same Wi-Fi can open what Kyora built while it runs (no account, no cloud, no
// cost): one folder at a time, on port 8765 (else 8766, 8767, any), at this PC's address on the network.
import http from 'node:http';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const TYPES: Record<string, string> = {
  '.html': 'text/html; charset=utf-8', '.htm': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.mjs': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8', '.json': 'application/json; charset=utf-8', '.svg': 'image/svg+xml', '.png': 'image/png', '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg', '.gif': 'image/gif', '.webp': 'image/webp', '.ico': 'image/x-icon', '.wasm': 'application/wasm', '.txt': 'text/plain; charset=utf-8',
  '.mp3': 'audio/mpeg', '.wav': 'audio/wav', '.ogg': 'audio/ogg', '.mp4': 'video/mp4', '.webm': 'video/webm', '.woff2': 'font/woff2', '.ttf': 'font/ttf',
};

export class LocalWebServer {
  private server?: http.Server;
  private folder = '';
  port = 0;

  /** Serve `folder`; the base link (http://<address on the network>:<port>/), or null when no port opens. */
  async serve(folder: string): Promise<string | null> {
    this.folder = path.resolve(folder);
    if (this.server && this.port) return LocalWebServer.link(this.port);
    for (const candidate of [8765, 8766, 8767, 0]) {
      const port = await this.listen(candidate);
      if (port) { this.port = port; return LocalWebServer.link(port); }
    }
    return null;
  }

  stop() {
    this.server?.close();
    this.server = undefined;
    this.port = 0;
  }

  private listen(port: number): Promise<number> {
    return new Promise((resolve) => {
      const server = http.createServer((req, res) => this.answer(req, res));
      server.once('error', () => resolve(0));
      server.listen(port, '0.0.0.0', () => {
        this.server = server;
        const a = server.address();
        resolve(typeof a === 'object' && a ? a.port : 0);
      });
    });
  }

  private answer(req: http.IncomingMessage, res: http.ServerResponse) {
    let rel: string;
    try { rel = decodeURIComponent(new URL(req.url ?? '/', 'http://x').pathname); } catch { rel = '/'; }
    let file = path.resolve(this.folder, '.' + rel);
    if (file !== this.folder && !file.startsWith(this.folder + path.sep)) { res.writeHead(403).end(); return; }
    try {
      if (fs.statSync(file).isDirectory()) file = path.join(file, 'index.html');
      const data = fs.readFileSync(file);
      res.writeHead(200, { 'content-type': TYPES[path.extname(file).toLowerCase()] ?? 'application/octet-stream', 'cache-control': 'no-cache' });
      res.end(req.method === 'HEAD' ? undefined : data);
    } catch {
      res.writeHead(404, { 'content-type': 'text/plain; charset=utf-8' }).end('Not found');
    }
  }

  /** The address other devices reach this PC at: the first private IPv4 address (Wi-Fi or Ethernet). */
  static address(): string {
    const all = Object.values(os.networkInterfaces()).flat().filter((a): a is os.NetworkInterfaceInfo => !!a && a.family === 'IPv4' && !a.internal);
    const lan = all.find((a) => /^(192\.168\.|10\.|172\.(1[6-9]|2\d|3[01])\.)/.test(a.address));
    return (lan ?? all[0])?.address ?? '127.0.0.1';
  }

  static link(port: number): string { return `http://${LocalWebServer.address()}:${port}/`; }
}
