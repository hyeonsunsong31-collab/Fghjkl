// The first-boot download: what the original fetched on demand (ModelDownloader: Kokoro, the Deep
// Think model) plus what the PC needs instead of Apple's built-in engines — llama.cpp and whisper.cpp
// for this PC's GPU, the language and speech models, Kokoro's ONNX model and voices, FFmpeg.
//
// Every file is pinned in setup\manifest.json (URLs with mirrors, size, SHA-256). Files this PC needs
// and does not have are fetched one after another: resumable (a .part file and HTTP ranges), retried,
// switched to the next mirror, checked against their SHA-256, archives unpacked into place. The
// onboarding card shows each row, the speed and the time left. Kyora works meanwhile, and each engine
// starts as soon as its files are in (the small 4B model first, so Kyora can talk while the 9B one
// arrives).
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { execFile } from 'node:child_process';
import type { DownloadItem, SetupState } from '../../shared/types';

export interface ManifestItem {
  id: string;
  /** The onboarding row it is counted in (several small files make one row). */
  row: string;
  /** Which PCs need it: every PC, only one with an NVIDIA GPU, or none until asked for (a model the
   *  user chooses to fetch, such as the video studio's picture model). */
  when: 'always' | 'nvidia' | 'ondemand';
  label?: string;
  labelKo?: string;
  urls: string[];
  size: number;
  sha256: string;
  /** Where it goes, relative to the program folder (a folder for archives). */
  dest: string;
  archive?: 'zip';
  /** The program an archive must hold, and the folder inside the archive that holds it. */
  expect?: string;
  inside?: string;
}

export interface Manifest {
  version: number;
  items: ManifestItem[];
  rows?: Record<string, { label: string; labelKo?: string }>;
}

type Fetch = (url: string, init?: { headers?: Record<string, string>; signal?: AbortSignal }) => Promise<Response>;

export interface FirstBootOptions {
  manifest: Manifest;
  /** The program folder (every dest is relative to it). */
  root: string;
  nvidia: () => Promise<boolean>;
  fetch?: Fetch;
  extract?: (archive: string, into: string) => Promise<void>;
  /** Free bytes on the program folder's drive (null: unknown). */
  freeBytes?: (dir: string) => number | null;
  onState?: (state: SetupState) => void;
  /** An item is in place: the app starts what can start now. */
  onInstalled?: (item: ManifestItem) => void | Promise<void>;
  /** An engine is about to be replaced: stop it if it runs from there. */
  release?: (item: ManifestItem) => Promise<void>;
  /** No bytes for this long ends an attempt (default 60 s). */
  stallMs?: number;
  log?: (line: string) => void;
}

interface Stamp { sha256: string; size: number; at: string }

const exists = (p: string) => { try { fs.statSync(p); return true; } catch { return false; } };
const fileSize = (p: string) => { try { return fs.statSync(p).size; } catch { return -1; } };
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

/** SHA-256 of a file, read in large blocks. */
export function sha256File(file: string): Promise<string> {
  return new Promise((resolve, reject) => {
    const hash = crypto.createHash('sha256');
    fs.createReadStream(file, { highWaterMark: 4 << 20 })
      .on('data', (d) => hash.update(d))
      .on('error', reject)
      .on('end', () => resolve(hash.digest('hex')));
  });
}

/** Unpacks with Windows' own tar.exe (bsdtar reads zip); elsewhere unzip (development, tests). */
export function defaultExtract(archive: string, into: string): Promise<void> {
  fs.mkdirSync(into, { recursive: true });
  const [cmd, args] = process.platform === 'win32'
    ? [path.join(process.env.SystemRoot ?? 'C:\\Windows', 'System32', 'tar.exe'), ['-xf', archive, '-C', into]]
    : archive.endsWith('.zip') || !/\.t?gz$/.test(archive) ? ['unzip', ['-q', '-o', archive, '-d', into]] : ['tar', ['-xzf', archive, '-C', into]];
  return new Promise((resolve, reject) => {
    execFile(cmd, args as string[], { windowsHide: true, maxBuffer: 16 << 20 }, (err, _out, stderr) => {
      if (err) reject(new Error(`could not unpack ${path.basename(archive)}: ${String(stderr || err.message).trim().slice(0, 300)}`));
      else resolve();
    });
  });
}

function defaultFreeBytes(dir: string): number | null {
  try {
    let d = dir;
    while (!exists(d) && path.dirname(d) !== d) d = path.dirname(d);
    const s = fs.statfsSync(d);
    return Number(s.bavail) * Number(s.bsize);
  } catch { return null; }
}

/** The file named `name` somewhere under `dir` (any letter case): the folder holding it. */
function findHolder(dir: string, name: string): string | null {
  const want = name.toLowerCase();
  const stack = [dir];
  while (stack.length) {
    const d = stack.pop()!;
    let entries: fs.Dirent[];
    try { entries = fs.readdirSync(d, { withFileTypes: true }); } catch { continue; }
    if (entries.some((e) => e.isFile() && e.name.toLowerCase() === want)) return d;
    for (const e of entries) if (e.isDirectory()) stack.push(path.join(d, e.name));
  }
  return null;
}

export class FirstBoot {
  state: SetupState = { running: false, done: false, items: [], bytesPerSecond: 0, secondsLeft: null, error: null };
  private stamps: Record<string, Stamp> = {};
  private readonly stampFile: string;
  private readonly downloads: string;
  private readonly fetch: Fetch;
  private readonly extract: (archive: string, into: string) => Promise<void>;
  private running?: Promise<boolean>;
  /** An on-demand row being fetched (fetchRow). */
  private onDemand?: Promise<boolean>;
  private received = new Map<string, number>();
  private itemState = new Map<string, DownloadItem['state']>();
  private itemError = new Map<string, string>();
  private planned: ManifestItem[] = [];
  private samples: { t: number; bytes: number }[] = [];
  private lastEmit = 0;
  private emitTimer?: NodeJS.Timeout;
  private nvidiaGPU?: boolean;

  constructor(private readonly o: FirstBootOptions) {
    this.stampFile = path.join(o.root, 'setup-state.json');
    this.downloads = path.join(o.root, 'downloads');
    this.fetch = o.fetch ?? ((url, init) => fetch(url, init));
    this.extract = o.extract ?? defaultExtract;
    try { this.stamps = JSON.parse(fs.readFileSync(this.stampFile, 'utf8')); } catch { this.stamps = {}; }
  }

  private log(line: string) { this.o.log?.(line); }

  /** Whether every file of an on-demand row is in place. */
  rowInstalled(row: string): boolean {
    const items = this.o.manifest.items.filter((i) => i.row === row);
    return items.length > 0 && items.every((i) => this.installed(i));
  }

  /** The size of an on-demand row still to fetch (bytes). */
  rowMissing(row: string): number {
    return this.o.manifest.items.filter((i) => i.row === row && !this.installed(i)).reduce((s, i) => s + i.size, 0);
  }

  /**
   * Fetch the files of one on-demand row (after any first-boot download in progress), each checked
   * and put in place as the first boot does; `onProgress` hears bytes received of the row's total.
   */
  async fetchRow(row: string, onProgress?: (p: { received: number; total: number; state: 'downloading' | 'verifying' | 'done' | 'failed'; error?: string }) => void): Promise<boolean> {
    // One download at a time: after the first boot's, and after another row's.
    while (this.running || this.onDemand) await (this.running ?? this.onDemand)!.catch(() => false);
    const items = this.o.manifest.items.filter((i) => i.row === row && i.when === 'ondemand');
    const missing = items.filter((i) => !this.installed(i));
    const total = items.reduce((s, i) => s + i.size, 0);
    const done = () => items.filter((i) => this.installed(i)).reduce((s, i) => s + i.size, 0);
    if (!missing.length) { onProgress?.({ received: total, total, state: 'done' }); return true; }
    const free = (this.o.freeBytes ?? defaultFreeBytes)(this.o.root);
    const need = missing.reduce((s, i) => s + i.size - Math.max(0, fileSize(this.partFile(i))), 0);
    if (free !== null && free < need * 1.1 + 512e6) {
      const error = `Not enough disk space: ${(need / 1e9).toFixed(1)} GB needed, ${(free / 1e9).toFixed(1)} GB free`;
      onProgress?.({ received: done(), total, state: 'failed', error });
      return false;
    }
    fs.mkdirSync(this.downloads, { recursive: true });
    const report = (state: 'downloading' | 'verifying') => {
      const received = done() + missing.filter((i) => !this.installed(i)).reduce((s, i) => s + Math.min(i.size, this.received.get(i.id) ?? 0), 0);
      onProgress?.({ received, total, state });
    };
    const ticker = setInterval(() => report('downloading'), 500);
    const run = (async () => {
      try {
        for (const item of missing) {
          this.received.set(item.id, Math.max(0, fileSize(this.partFile(item))));
          await this.fetchItem(item);
          this.received.set(item.id, item.size);
          report('verifying');
          try { await this.o.onInstalled?.(item); } catch (e: any) { this.log(`after ${item.id}: ${e?.message ?? e}`); }
        }
        onProgress?.({ received: total, total, state: 'done' });
        return true;
      } catch (e: any) {
        this.log(`${row} failed: ${e?.message ?? e}`);
        onProgress?.({ received: done(), total, state: 'failed', error: String(e?.message ?? e) });
        return false;
      } finally {
        clearInterval(ticker);
      }
    })();
    this.onDemand = run;
    try { return await run; } finally { if (this.onDemand === run) this.onDemand = undefined; }
  }

  private async hasNvidia(): Promise<boolean> {
    this.nvidiaGPU ??= await this.o.nvidia().catch(() => false);
    return this.nvidiaGPU;
  }

  /** In place: an archive's program is there with the recorded hash; a file has its size and hash. */
  installed(item: ManifestItem): boolean {
    const stamp = this.stamps[item.id];
    const target = path.join(this.o.root, item.dest);
    if (stamp?.sha256 !== item.sha256) return false;
    return item.archive ? exists(path.join(target, item.expect ?? '')) : fileSize(target) === item.size;
  }

  /** What this PC still needs, in the order to fetch it (with an NVIDIA GPU its Vulkan and CPU
   *  engines are spares: they come last). */
  async needed(): Promise<ManifestItem[]> {
    const nvidia = await this.hasNvidia();
    const wanted = this.o.manifest.items.filter((i) => i.when === 'always' || (i.when === 'nvidia' && nvidia));
    const spare = (i: ManifestItem) => nvidia && i.when === 'always' && /^bin\/(llama\/(vulkan|cpu)|whisper\/cpu)/.test(i.dest);
    const missing = wanted.filter((i) => !this.installed(i));
    return [...missing.filter((i) => !spare(i)), ...missing.filter(spare)];
  }

  /** The state shown before anything runs (the rows and their sizes, or done). */
  async preview(): Promise<SetupState> {
    this.planned = await this.needed();
    for (const i of this.planned) { this.itemState.set(i.id, 'waiting'); this.received.set(i.id, 0); }
    this.state = { running: false, done: this.planned.length === 0, items: this.rows(), bytesPerSecond: 0, secondsLeft: null, error: null };
    return this.state;
  }

  /** Download everything still needed. Resolves true when all of it is in place. */
  run(): Promise<boolean> {
    // After an on-demand row being fetched (one download at a time).
    this.running ??= (async () => {
      while (this.onDemand) await this.onDemand.catch(() => false);
      return this.runOnce();
    })().finally(() => { this.running = undefined; });
    return this.running;
  }

  get isRunning(): boolean { return !!this.running; }

  private async runOnce(): Promise<boolean> {
    this.planned = await this.needed();
    this.received.clear(); this.itemState.clear(); this.itemError.clear(); this.samples = [];
    for (const i of this.planned) { this.itemState.set(i.id, 'waiting'); this.received.set(i.id, 0); }
    if (!this.planned.length) {
      this.state = { running: false, done: true, items: [], bytesPerSecond: 0, secondsLeft: null, error: null };
      this.emit(true);
      return true;
    }
    fs.mkdirSync(this.downloads, { recursive: true });
    // Room for everything still to come, plus unpacking.
    const total = this.planned.reduce((s, i) => s + i.size - Math.max(0, fileSize(this.partFile(i))), 0);
    const free = (this.o.freeBytes ?? defaultFreeBytes)(this.o.root);
    if (free !== null && free < total * 1.1 + 512e6) {
      const gb = (n: number) => (n / 1e9).toFixed(1);
      this.state = { ...this.state, running: false, done: false, items: this.rows(), error: `Not enough disk space: ${gb(total)} GB needed, ${gb(free)} GB free` };
      this.emit(true);
      return false;
    }
    this.state = { running: true, done: false, items: this.rows(), bytesPerSecond: 0, secondsLeft: null, error: null };
    this.emit(true);
    let failures = 0;
    for (const item of this.planned) {
      try {
        await this.fetchItem(item);
        this.itemState.set(item.id, 'done');
        this.received.set(item.id, item.size);
        this.emit(true);
        try { await this.o.onInstalled?.(item); } catch (e: any) { this.log(`after ${item.id}: ${e?.message ?? e}`); }
      } catch (e: any) {
        failures++;
        this.itemState.set(item.id, 'failed');
        this.itemError.set(item.id, String(e?.message ?? e));
        this.log(`${item.id} failed: ${e?.message ?? e}`);
        this.emit(true);
      }
    }
    const ok = failures === 0;
    this.state = {
      running: false, done: ok, items: this.rows(), bytesPerSecond: 0, secondsLeft: null,
      error: ok ? null : `${failures} download${failures === 1 ? '' : 's'} failed — check the connection and try again`,
    };
    this.emit(true);
    return ok;
  }

  private partFile(item: ManifestItem) { return path.join(this.downloads, `${item.id}.part`); }

  private async fetchItem(item: ManifestItem) {
    const part = this.partFile(item);
    const target = path.join(this.o.root, item.dest);
    // A file already there (copied by hand, or before the record was kept): checked, not fetched.
    if (!item.archive && fileSize(target) === item.size) {
      this.itemState.set(item.id, 'verifying'); this.emit(true);
      if (await sha256File(target) === item.sha256) { this.stamp(item); return; }
    }
    this.itemState.set(item.id, 'downloading');
    this.emit(true);
    await this.download(item, part);
    this.itemState.set(item.id, 'verifying');
    this.emit(true);
    const hash = await sha256File(part);
    if (hash !== item.sha256) {
      fs.rmSync(part, { force: true });
      throw new Error(`the file did not match its SHA-256 (got ${hash.slice(0, 12)}…)`);
    }
    await this.place(item, part, target);
    this.stamp(item);
  }

  private async download(item: ManifestItem, part: string) {
    let lastError = 'no address to download from';
    for (const url of item.urls) {
      for (let attempt = 1; attempt <= 3; attempt++) {
        let have = Math.max(0, fileSize(part));
        if (have > item.size) { fs.rmSync(part, { force: true }); have = 0; }
        this.received.set(item.id, have);
        if (have === item.size) return;
        const abort = new AbortController();
        let watchdog: NodeJS.Timeout | undefined;
        const arm = () => { clearTimeout(watchdog); watchdog = setTimeout(() => abort.abort(new Error('no data for a minute')), this.o.stallMs ?? 60_000); };
        try {
          arm();
          const res = await this.fetch(url, { headers: have ? { Range: `bytes=${have}-` } : {}, signal: abort.signal });
          if (res.status === 416) { fs.rmSync(part, { force: true }); continue; }
          // Not there (or refused): the next address, not the same one again.
          if (res.status >= 400 && res.status < 500 && res.status !== 408 && res.status !== 429) {
            lastError = `${new URL(url).host}: HTTP ${res.status}`;
            this.log(`${item.id}: ${lastError}`);
            break;
          }
          if (!res.ok || !res.body) throw new Error(`HTTP ${res.status}`);
          if (have && res.status !== 206) have = 0;   // the server sent it whole: start over
          const out = fs.createWriteStream(part, { flags: have ? 'a' : 'w' });
          const done = new Promise<void>((resolve, reject) => { out.on('error', reject); out.on('finish', () => resolve()); });
          const reader = res.body.getReader();
          let got = have;
          try {
            for (;;) {
              const { done: end, value } = await reader.read();
              if (end) break;
              arm();
              got += value.length;
              this.received.set(item.id, got);
              this.noteBytes(value.length);
              if (!out.write(value)) await new Promise<void>((r) => out.once('drain', () => r()));
            }
          } finally {
            out.end();
            await done;
          }
          if (fileSize(part) === item.size) return;
          throw new Error(fileSize(part) > item.size ? 'more data than expected' : 'the connection closed early');
        } catch (e: any) {
          lastError = `${new URL(url).host}: ${e?.message ?? e}`;
          this.log(`${item.id}: ${lastError} (attempt ${attempt})`);
          await sleep(Math.min(15_000, 1500 * attempt * attempt));
        } finally {
          clearTimeout(watchdog);
        }
      }
    }
    throw new Error(lastError);
  }

  private async place(item: ManifestItem, part: string, target: string) {
    if (!item.archive) {
      fs.mkdirSync(path.dirname(target), { recursive: true });
      fs.rmSync(target, { force: true });
      fs.renameSync(part, target);
      return;
    }
    const unpack = path.join(this.downloads, `${item.id}.unpack`);
    fs.rmSync(unpack, { recursive: true, force: true });
    try {
      await this.extract(part, unpack);
      let from = path.join(unpack, ...(item.inside ? item.inside.split('/') : []));
      if (item.expect && !exists(path.join(from, item.expect))) from = findHolder(unpack, item.expect) ?? from;
      if (item.expect && !exists(path.join(from, item.expect))) throw new Error(`${item.expect} is not in the archive`);
      await this.o.release?.(item);
      fs.mkdirSync(target, { recursive: true });
      fs.cpSync(from, target, { recursive: true, force: true });
    } finally {
      fs.rmSync(unpack, { recursive: true, force: true });
    }
    fs.rmSync(part, { force: true });
  }

  private stamp(item: ManifestItem) {
    this.stamps[item.id] = { sha256: item.sha256, size: item.size, at: new Date().toISOString() };
    const tmp = `${this.stampFile}.tmp`;
    fs.mkdirSync(path.dirname(this.stampFile), { recursive: true });
    fs.writeFileSync(tmp, JSON.stringify(this.stamps, null, 2));
    fs.renameSync(tmp, this.stampFile);
  }

  private noteBytes(n: number) {
    const now = Date.now();
    const last = this.samples[this.samples.length - 1];
    this.samples.push({ t: now, bytes: (last?.bytes ?? 0) + n });
    while (this.samples.length > 2 && now - this.samples[0].t > 6000) this.samples.shift();
    this.emit(false);
  }

  /** The rows the onboarding card shows (small files of one kind summed into one row). */
  private rows(): DownloadItem[] {
    const rows = new Map<string, DownloadItem>();
    const order: DownloadItem['state'][] = ['failed', 'downloading', 'verifying', 'waiting', 'skipped', 'done'];
    for (const item of this.planned) {
      const named = this.o.manifest.rows?.[item.row];
      const row = rows.get(item.row) ?? {
        id: item.row, label: named?.label ?? item.label ?? item.id, labelKo: named?.labelKo ?? item.labelKo,
        received: 0, total: 0, state: 'done' as DownloadItem['state'],
      };
      row.total += item.size;
      row.received += Math.min(item.size, this.received.get(item.id) ?? 0);
      const s = this.itemState.get(item.id) ?? 'waiting';
      // A row is as far as its least finished file (any failure shows).
      if (order.indexOf(s) < order.indexOf(row.state)) row.state = s;
      const err = this.itemError.get(item.id);
      if (err) row.error = err;
      rows.set(item.row, row);
    }
    // A row with some files done and the rest waiting is still on its way.
    for (const row of rows.values()) if (row.state === 'waiting' && row.received > 0) row.state = 'downloading';
    return [...rows.values()];
  }

  private emit(now: boolean) {
    const send = () => {
      this.lastEmit = Date.now();
      const first = this.samples[0], last = this.samples[this.samples.length - 1];
      const speed = first && last && last.t > first.t ? ((last.bytes - first.bytes) * 1000) / (last.t - first.t) : 0;
      const remaining = this.planned.reduce((s, i) => s + Math.max(0, i.size - (this.received.get(i.id) ?? 0)), 0);
      this.state = {
        ...this.state, items: this.rows(),
        bytesPerSecond: this.state.running ? speed : 0,
        secondsLeft: this.state.running && speed > 0 ? Math.round(remaining / speed) : null,
      };
      this.o.onState?.(this.state);
    };
    clearTimeout(this.emitTimer);
    if (now || Date.now() - this.lastEmit >= 250) send();
    else this.emitTimer = setTimeout(send, 250);
  }
}
