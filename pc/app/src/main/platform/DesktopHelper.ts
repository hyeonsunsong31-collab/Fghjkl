// Client for KyoraDesktop.exe, the small C# helper compiled on the user's PC at setup
// (pc/helper/KyoraDesktop.cs): attaching windows behind the desktop icons, mouse input for the
// wallpaper, full-screen detection, volume, brightness, power status, media keys and wallpapers.
//
// Protocol: one JSON object per line on stdin/stdout. Requests {id, method, params}; answers
// {id, result} or {id, error}; events {event, data} (mouse, power, fullscreen, display).
import { spawn, type ChildProcessWithoutNullStreams } from 'node:child_process';
import { EventEmitter } from 'node:events';
import fs from 'node:fs';
import { helperExe } from '../paths';
import { Log } from '../support/log';

export class HelperError extends Error {}

type Pending = { resolve: (v: any) => void; reject: (e: Error) => void; timer: NodeJS.Timeout };

class DesktopHelperClient extends EventEmitter {
  private proc?: ChildProcessWithoutNullStreams;
  private next = 1;
  private pending = new Map<number, Pending>();
  private buffer = '';
  private restarts: number[] = [];
  private stopping = false;

  get available(): boolean { return process.platform === 'win32' && fs.existsSync(helperExe()); }
  get running(): boolean { return !!this.proc; }

  private ensure(): ChildProcessWithoutNullStreams {
    if (this.proc) return this.proc;
    if (!this.available) throw new HelperError('KyoraDesktop helper is not installed');
    const proc = spawn(helperExe(), ['--serve'], { stdio: ['pipe', 'pipe', 'pipe'], windowsHide: true });
    this.proc = proc;
    this.buffer = '';
    proc.stdout.setEncoding('utf8');
    proc.stdout.on('data', (d: string) => this.onData(d));
    proc.stderr.on('data', (d) => Log.app.warn(`KyoraDesktop: ${String(d).trim()}`));
    proc.stdin.on('error', () => {});
    proc.on('error', (e) => Log.app.error(`KyoraDesktop failed to start: ${e.message}`));
    proc.on('exit', (code) => {
      if (this.proc !== proc) return;
      this.proc = undefined;
      for (const p of this.pending.values()) { clearTimeout(p.timer); p.reject(new HelperError(`KyoraDesktop exited (${code})`)); }
      this.pending.clear();
      this.emit('exit', code);
      if (this.stopping) return;
      const now = Date.now();
      this.restarts = this.restarts.filter((t) => now - t < 60_000);
      this.restarts.push(now);
      if (this.restarts.length <= 5) setTimeout(() => { try { this.ensure(); this.emit('restarted'); } catch { /* not installed */ } }, 1000);
    });
    return proc;
  }

  private onData(d: string) {
    this.buffer += d;
    let nl: number;
    while ((nl = this.buffer.indexOf('\n')) >= 0) {
      const line = this.buffer.slice(0, nl).trim();
      this.buffer = this.buffer.slice(nl + 1);
      if (!line) continue;
      let msg: any;
      try { msg = JSON.parse(line); } catch { continue; }
      if (msg.event) { this.emit(msg.event, msg.data); continue; }
      const p = this.pending.get(msg.id);
      if (!p) continue;
      this.pending.delete(msg.id);
      clearTimeout(p.timer);
      if (msg.error) p.reject(new HelperError(String(msg.error))); else p.resolve(msg.result);
    }
  }

  /** Starts the helper (no-op when it is not installed). */
  start() { try { this.ensure(); } catch { /* not installed (development on Linux) */ } }

  call<T = any>(method: string, params: Record<string, unknown> = {}, timeoutMs = 10_000): Promise<T> {
    return new Promise<T>((resolve, reject) => {
      let proc: ChildProcessWithoutNullStreams;
      try { proc = this.ensure(); } catch (e) { reject(e); return; }
      const id = this.next++;
      const timer = setTimeout(() => { this.pending.delete(id); reject(new HelperError(`KyoraDesktop ${method} timed out`)); }, timeoutMs);
      this.pending.set(id, { resolve, reject, timer });
      proc.stdin.write(JSON.stringify({ id, method, params }) + '\n');
    });
  }

  stop() {
    this.stopping = true;
    this.proc?.stdin.end();
    const proc = this.proc;
    setTimeout(() => proc?.kill(), 1500);
  }
}

export const DesktopHelper = new DesktopHelperClient();
