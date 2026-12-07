// Minimal Node client for kyora-core (used by tests and CI; the Electron app has its own TS client).
import { spawn } from 'node:child_process';

export class CoreClient {
  constructor(exe, args = []) {
    this.proc = spawn(exe, args, { stdio: ['pipe', 'pipe', 'pipe'], windowsHide: true });
    this.next = 1;
    this.pending = new Map();
    this.handlers = new Map();
    this.listeners = new Map();
    this.buf = Buffer.alloc(0);
    this.stderr = '';
    this.proc.stdout.on('data', (d) => this.onData(d));
    this.proc.stderr.on('data', (d) => { this.stderr += d.toString(); });
    this.exited = new Promise((resolve) => this.proc.on('exit', (code) => {
      for (const { reject } of this.pending.values()) reject(new Error(`kyora-core exited (${code})`));
      this.pending.clear();
      resolve(code);
    }));
    this.ready = new Promise((resolve) => this.once('sys.ready', resolve));
  }

  once(method, fn) {
    const list = this.listeners.get(method) ?? [];
    const wrap = (p, b) => { this.off(method, wrap); fn(p, b); };
    list.push(wrap);
    this.listeners.set(method, list);
  }
  on(method, fn) { const l = this.listeners.get(method) ?? []; l.push(fn); this.listeners.set(method, l); }
  off(method, fn) { this.listeners.set(method, (this.listeners.get(method) ?? []).filter((x) => x !== fn)); }
  /** Serves a reverse call from the core (host.*). */
  handle(method, fn) { this.handlers.set(method, fn); }

  static pack(obj, blobs) {
    const parts = [];
    let size = 0;
    const json = JSON.stringify(obj, (_k, v) => {
      if (v instanceof Uint8Array || v instanceof Float32Array || v instanceof Int16Array || v instanceof Uint32Array) {
        while (size % 8) { parts.push(Buffer.alloc(1)); size++; }
        const b = Buffer.from(v.buffer, v.byteOffset, v.byteLength);
        const ref = { $bin: [size, b.length] };
        parts.push(b); size += b.length;
        return ref;
      }
      return v;
    });
    const header = Buffer.from(json, 'utf8');
    const binary = Buffer.concat(parts, size);
    const head = Buffer.alloc(8);
    head.writeUInt32LE(header.length, 0);
    head.writeUInt32LE(binary.length, 4);
    return Buffer.concat([head, header, binary]);
  }

  static unpack(value, binary) {
    if (Array.isArray(value)) return value.map((v) => CoreClient.unpack(v, binary));
    if (value && typeof value === 'object') {
      if (Array.isArray(value.$bin) && Object.keys(value).length === 1) {
        const [off, len] = value.$bin;
        return binary.subarray(off, off + len);
      }
      const out = {};
      for (const [k, v] of Object.entries(value)) out[k] = CoreClient.unpack(v, binary);
      return out;
    }
    return value;
  }

  onData(d) {
    this.buf = this.buf.length ? Buffer.concat([this.buf, d]) : d;
    while (this.buf.length >= 8) {
      const hl = this.buf.readUInt32LE(0), bl = this.buf.readUInt32LE(4);
      if (this.buf.length < 8 + hl + bl) break;
      const header = JSON.parse(this.buf.subarray(8, 8 + hl).toString('utf8'));
      const binary = Buffer.from(this.buf.subarray(8 + hl, 8 + hl + bl));
      this.buf = this.buf.subarray(8 + hl + bl);
      this.dispatch(header, binary);
    }
  }

  async dispatch(h, binary) {
    if (h.method && typeof h.id === 'number' && h.id < 0) {
      const fn = this.handlers.get(h.method);
      try {
        if (!fn) throw new Error(`no handler for ${h.method}`);
        const result = await fn(CoreClient.unpack(h.params, binary));
        this.proc.stdin.write(CoreClient.pack({ id: h.id, result: result ?? {} }));
      } catch (e) {
        this.proc.stdin.write(CoreClient.pack({ id: h.id, error: { code: -32000, message: String(e?.message ?? e) } }));
      }
      return;
    }
    if (h.method) {
      for (const fn of this.listeners.get(h.method) ?? []) fn(CoreClient.unpack(h.params, binary), binary);
      return;
    }
    const p = this.pending.get(h.id);
    if (!p) return;
    this.pending.delete(h.id);
    if (h.error) p.reject(Object.assign(new Error(h.error.message), { code: h.error.code }));
    else p.resolve(CoreClient.unpack(h.result, binary));
  }

  call(method, params = {}) {
    const id = this.next++;
    return new Promise((resolve, reject) => {
      this.pending.set(id, { resolve, reject });
      this.proc.stdin.write(CoreClient.pack({ id, method, params }));
    });
  }

  close() { this.proc.stdin.end(); return this.exited; }
}
