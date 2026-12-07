// Client for kyora-core (the original Swift Core compiled for the PC), over its stdio protocol:
//
//   [u32 header length][u32 binary length][header: UTF-8 JSON][binary]   (little endian)
//
// The JSON header follows JSON-RPC 2.0 shapes. Typed arrays in params travel in the binary section
// as {"$bin":[offset,length]} (8-byte aligned); blobs in results come back as Uint8Array views.
// Negative ids are reverse calls from the core (host.*), answered by handlers set with handle().
import { spawn, type ChildProcessWithoutNullStreams } from 'node:child_process';
import { EventEmitter } from 'node:events';

export type Json = null | boolean | number | string | Json[] | { [key: string]: Json | Uint8Array | Float32Array | Int16Array | Uint32Array | undefined };

export class CoreError extends Error {
  constructor(message: string, readonly code: number) { super(message); }
}

type Pending = { resolve: (v: any) => void; reject: (e: Error) => void; method: string };
type ReverseHandler = (params: any) => Promise<unknown> | unknown;

function isTyped(v: unknown): v is Uint8Array | Float32Array | Int16Array | Uint32Array | Float64Array {
  return v instanceof Uint8Array || v instanceof Float32Array || v instanceof Int16Array || v instanceof Uint32Array || v instanceof Float64Array;
}

export function pack(obj: unknown): Buffer {
  const parts: Buffer[] = [];
  let size = 0;
  const json = JSON.stringify(obj, (_k, v) => {
    if (isTyped(v)) {
      const pad = (8 - (size % 8)) % 8;
      if (pad) { parts.push(Buffer.alloc(pad)); size += pad; }
      const b = Buffer.from(v.buffer, v.byteOffset, v.byteLength);
      parts.push(b);
      const ref = { $bin: [size, b.length] };
      size += b.length;
      return ref;
    }
    return v;
  });
  const header = Buffer.from(json, 'utf8');
  const head = Buffer.alloc(8);
  head.writeUInt32LE(header.length, 0);
  head.writeUInt32LE(size, 4);
  return Buffer.concat([head, header, ...parts]);
}

export function unpack(value: any, binary: Buffer): any {
  if (Array.isArray(value)) return value.map((v) => unpack(v, binary));
  if (value && typeof value === 'object') {
    if (Array.isArray(value.$bin) && Object.keys(value).length === 1) {
      const [off, len] = value.$bin as [number, number];
      return new Uint8Array(binary.buffer, binary.byteOffset + off, len);
    }
    const out: Record<string, unknown> = {};
    for (const [k, v] of Object.entries(value)) out[k] = unpack(v, binary);
    return out;
  }
  return value;
}

/** A Float32Array over blob bytes (zero copy when aligned, which the core guarantees). */
export function floats(bytes: Uint8Array): Float32Array {
  if (bytes.byteOffset % 4 === 0) return new Float32Array(bytes.buffer, bytes.byteOffset, bytes.byteLength >> 2);
  return new Float32Array(bytes.slice().buffer);
}

export interface CoreOptions {
  /** Arguments for kyora-core. */
  args?: string[];
  /** Restart the process when it exits unexpectedly (state objects must then be recreated). */
  restart?: boolean;
  log?: (line: string) => void;
}

/**
 * One kyora-core process. Emits 'ready' (sys.ready info) after every (re)start, 'exit' when the process
 * ends, and every core notification by its method name (e.g. 'lattice.tick').
 */
export class KyoraCore extends EventEmitter {
  private proc?: ChildProcessWithoutNullStreams;
  private next = 1;
  private pending = new Map<number, Pending>();
  private handlers = new Map<string, ReverseHandler>();
  private chunks: Buffer[] = [];
  private buffered = 0;
  private stopping = false;
  private restarts: number[] = [];
  stderrTail = '';
  generation = 0;
  ready: Promise<{ protocolVersion: number; build: string; pid: number }>;
  private resolveReady!: (info: any) => void;

  constructor(readonly exe: string, private readonly options: CoreOptions = {}) {
    super();
    this.setMaxListeners(50);
    this.ready = new Promise((r) => { this.resolveReady = r; });
  }

  start(): Promise<{ protocolVersion: number; build: string; pid: number }> {
    this.stopping = false;
    this.spawnProcess();
    return this.ready;
  }

  private spawnProcess() {
    const proc = spawn(this.exe, this.options.args ?? [], { stdio: ['pipe', 'pipe', 'pipe'], windowsHide: true });
    this.proc = proc;
    this.chunks = [];
    this.buffered = 0;
    proc.stdout.on('data', (d: Buffer) => this.onData(d));
    proc.stderr.on('data', (d: Buffer) => {
      const text = d.toString('utf8');
      this.stderrTail = (this.stderrTail + text).slice(-8000);
      this.options.log?.(text.trimEnd());
    });
    proc.stdin.on('error', () => { /* the exit handler reports it */ });
    proc.on('error', (e) => this.options.log?.(`kyora-core failed to start: ${e.message}`));
    proc.on('exit', (code, signal) => {
      if (this.proc !== proc) return;
      this.proc = undefined;
      for (const p of this.pending.values()) p.reject(new CoreError(`kyora-core exited (${code ?? signal}) during ${p.method}`, -32099));
      this.pending.clear();
      this.emit('exit', code, signal);
      if (!this.stopping && this.options.restart) {
        const now = Date.now();
        this.restarts = this.restarts.filter((t) => now - t < 60_000);
        this.restarts.push(now);
        const delay = this.restarts.length > 3 ? 5_000 : 250;
        this.ready = new Promise((r) => { this.resolveReady = r; });
        setTimeout(() => { if (!this.stopping) this.spawnProcess(); }, delay);
      }
    });
  }

  get running(): boolean { return !!this.proc; }

  /** Serves a reverse call from the core (host.designer, host.ask, …). */
  handle(method: string, fn: ReverseHandler) { this.handlers.set(method, fn); }

  private onData(d: Buffer) {
    this.chunks.push(d);
    this.buffered += d.length;
    while (this.buffered >= 8) {
      let buf = this.chunks.length === 1 ? this.chunks[0] : Buffer.concat(this.chunks, this.buffered);
      this.chunks = [buf];
      const hl = buf.readUInt32LE(0), bl = buf.readUInt32LE(4);
      if (buf.length < 8 + hl + bl) return;
      const header = JSON.parse(buf.toString('utf8', 8, 8 + hl));
      // Own, aligned copy of the binary section (Buffer.alloc is never a pool slice).
      const binary = Buffer.alloc(bl);
      buf.copy(binary, 0, 8 + hl, 8 + hl + bl);
      buf = buf.subarray(8 + hl + bl);
      this.chunks = buf.length ? [buf] : [];
      this.buffered = buf.length;
      this.dispatch(header, binary);
    }
  }

  private async dispatch(h: any, binary: Buffer) {
    if (h.method && typeof h.id === 'number' && h.id < 0) {
      const fn = this.handlers.get(h.method);
      try {
        if (!fn) throw new Error(`no handler for ${h.method}`);
        const result = await fn(unpack(h.params, binary));
        this.write({ id: h.id, result: result ?? {} });
      } catch (e: any) {
        this.write({ id: h.id, error: { code: -32000, message: String(e?.message ?? e) } });
      }
      return;
    }
    if (h.method) {
      const params = unpack(h.params, binary);
      if (h.method === 'sys.ready') { this.generation++; this.resolveReady(params); this.emit('ready', params); }
      this.emit(h.method, params);
      return;
    }
    const p = this.pending.get(h.id);
    if (!p) return;
    this.pending.delete(h.id);
    if (h.error) p.reject(new CoreError(`${p.method}: ${h.error.message}`, h.error.code));
    else p.resolve(unpack(h.result, binary));
  }

  private write(obj: unknown) {
    const proc = this.proc;
    if (!proc) throw new CoreError('kyora-core is not running', -32099);
    proc.stdin.write(pack(obj));
  }

  call<T = any>(method: string, params: unknown = {}): Promise<T> {
    return new Promise<T>((resolve, reject) => {
      if (!this.proc) { reject(new CoreError(`kyora-core is not running (${method})`, -32099)); return; }
      const id = this.next++;
      this.pending.set(id, { resolve, reject, method });
      try { this.write({ id, method, params }); } catch (e: any) { this.pending.delete(id); reject(e); }
    });
  }

  async stop(timeoutMs = 3000): Promise<void> {
    this.stopping = true;
    const proc = this.proc;
    if (!proc) return;
    await new Promise<void>((resolve) => {
      const t = setTimeout(() => { proc.kill(); resolve(); }, timeoutMs);
      proc.once('exit', () => { clearTimeout(t); resolve(); });
      proc.stdin.end();
    });
  }
}
