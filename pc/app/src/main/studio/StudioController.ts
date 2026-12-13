// The local development studio inside Kyora (Studio/StudioController.swift): workspace slots, each with
// its own files, stacked requests, versions and a terminal (the Kyora shell). Requests build or adjust
// the workspace's product — tested templates first, the coding agent for everything else (and for code
// Kyora did not make); web products get a preview, a self-check and a link for the Wi-Fi, file products a
// file to save. The store, the shell, the templates, the converters and the edits are the original
// Core's (API_Studio.swift); this side answers what the shell asks the app (StudioHost) and talks to the
// language model. One studio call to the core at a time.
import { net, shell as electronShell } from 'electron';
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import type { CoreAPI } from '../core/CoreAPI';
import type { GrammarResult } from '../../shared/types';
import { JarvisPaths } from '../paths';
import { Log } from '../support/log';
import { CodeAgent, type AgentWorkspace, type CodeEditJSON } from './CodeAgent';
import { LocalWebServer } from './LocalWebServer';
import { checkPage } from './PageProbe';

/** How a request ended (StudioController.Outcome). */
export interface StudioOutcome { ok: boolean; summary: string; checks: string[]; version?: number | null }

export interface TerminalLine { id: number; text: string; kind: 'input' | 'output' | 'error' | 'info' }
export interface WorkRequestJSON {
  id: string; text: string; created: number; status: 'queued' | 'running' | 'done' | 'failed' | 'cancelled';
  summary?: string | null; version?: number | null; attempts: number; checks: string[]; korean: boolean; started?: number | null; finished?: number | null;
}
export interface ProductJSON { kind: string; title: string; entry?: string | null; template?: string | null; brief?: string | null; stack?: string | null; origin?: string | null }
export interface WorkspaceJSON { id: string; name: string; product?: ProductJSON | null; requests: WorkRequestJSON[]; versions: { number: number; summary: string }[] }
interface StateJSON { workspaces: WorkspaceJSON[]; activeID: string | null; files: string[]; root: string | null }
interface ShellResult { stdout: string; stderr: string; status: number; combined: string; cwd: string }
interface Build { files: Record<string, string>; entry: string; title: string; template: string; kind: string; handled: string[]; unhandled: string[]; howTo: string }

/** A path as one shell word. */
export function quote(p: string): string { return "'" + p.replace(/'/g, "'\\''") + "'"; }

export class StudioController {
  readonly installed = true;
  workspaces: WorkspaceJSON[] = [];
  activeID: string | null = null;
  lines: TerminalLine[] = [];
  files: string[] = [];
  root: string | null = null;
  busy = false;
  /** The web product shown in the preview tab (a file on disk), and a counter that reloads it. */
  previewFile: string | null = null;
  previewReload = 0;
  /** A link other devices on the same Wi-Fi can open while Kyora runs. */
  shareLink: string | null = null;
  /** A finished file the user can save or send. */
  delivery: { file: string; title: string } | null = null;
  /** A request finished: its language, the outcome and the product's link (web products). */
  onFinished?: (korean: boolean, outcome: StudioOutcome, link: string | null) => void;
  /** Something the panel shows changed. */
  onChange?: () => void;

  private serial: Promise<unknown> = Promise.resolve();
  private transcripts = new Map<string, TerminalLine[]>();
  private nextLine = 1;
  private queueRunning = false;
  /** Requests that go to the coding agent even when a template would fit ("ai …", "fix", files sent with work). */
  private agentRequests = new Set<string>();
  private readonly server = new LocalWebServer();
  readonly agent: CodeAgent;
  private opened: Promise<void> | null = null;

  constructor(private readonly core: CoreAPI, agent: CodeAgent) {
    this.agent = agent;
  }

  /** One studio call at a time (the store and the shells are not shared between threads). */
  private call<T>(method: string, params: unknown = {}): Promise<T> {
    const p = this.serial.then(() => this.core.call<T>(method, params));
    this.serial = p.catch(() => undefined);
    return p;
  }

  /** Open the store (Documents › Kyora › Workspaces) and answer the shell's questions. */
  open(): Promise<void> {
    this.opened ??= (async () => {
      this.core.handle('host.perform', (p: any) => this.perform(p));
      this.core.handle('host.agent', (p: any) => this.agentCall(p));
      this.core.handle('host.fetch', (p: any) => this.fetch(String(p?.url ?? '')));
      this.adopt(await this.call<StateJSON>('studio.open', { root: path.join(JarvisPaths.root, 'Workspaces') }));
    })();
    this.opened.catch((e) => { this.opened = null; Log.studio.error(`Studio: the workspaces did not open (${e?.message ?? e})`); });
    return this.opened;
  }

  get active(): WorkspaceJSON | null { return this.workspaces.find((w) => w.id === this.activeID) ?? null; }
  /** The active workspace has a product that requests adjust. */
  get hasActiveProduct(): boolean { return !!this.active?.product; }

  private adopt(s: StateJSON) {
    this.workspaces = s.workspaces;
    this.activeID = s.activeID;
    this.files = s.files;
    this.root = s.root;
    this.lines = this.activeID ? this.transcripts.get(this.activeID) ?? [] : [];
    this.onChange?.();
  }

  async refresh() { await this.open(); this.adopt(await this.call<StateJSON>('studio.state')); }

  // MARK: Workspaces ------------------------------------------------------------------------------------

  async newWorkspace(name?: string) { await this.open(); this.adopt(await this.call<StateJSON>('studio.create', { name: name ?? '' })); }

  async select(id: string) {
    await this.open();
    this.previewFile = null;
    this.shareLink = null;
    this.adopt(await this.call<StateJSON>('studio.activate', { id }));
  }

  async rename(id: string, name: string) { if (name.trim()) this.adopt(await this.call<StateJSON>('studio.rename', { id, name })); }

  async delete(id: string) {
    this.transcripts.delete(id);
    this.adopt(await this.call<StateJSON>('studio.delete', { id }));
  }

  // MARK: Terminal --------------------------------------------------------------------------------------

  log(text: string, kind: TerminalLine['kind'] = 'info') {
    const id = this.activeID;
    if (!id) return;
    const t = this.transcripts.get(id) ?? [];
    t.push({ id: this.nextLine++, text, kind });
    if (t.length > 600) t.splice(0, t.length - 600);
    this.transcripts.set(id, t);
    this.lines = [...t];
    this.onChange?.();
  }

  /** Run a command line in the active workspace's shell. */
  async run(line: string): Promise<ShellResult | null> {
    const clean = line.trim();
    await this.open();
    const id = this.activeID;
    if (!clean || !id) return null;
    this.log('$ ' + clean, 'input');
    this.busy = true;
    this.onChange?.();
    let out: ShellResult;
    try {
      out = await this.call<ShellResult>('shell.run', { id, line: clean });
    } catch (e: any) {
      out = { stdout: '', stderr: String(e?.message ?? e), status: 1, combined: String(e?.message ?? e), cwd: '/' };
    }
    this.busy = false;
    const text = out.combined.replace(/^\n+|\n+$/g, '');
    if (text) this.log(text, out.status === 0 ? 'output' : 'error');
    await this.refresh();
    return out;
  }

  // MARK: Requests --------------------------------------------------------------------------------------

  /** Stack a build or adjustment request on the active workspace and work through the queue. */
  request(text: string, korean: boolean, forceAgent = false): string {
    const clean = text.trim();
    if (!clean) return '';
    void (async () => {
      await this.open();
      const id = this.activeID;
      if (!id) return;
      const r = (await this.call<{ request: WorkRequestJSON | null }>('studio.enqueue', { id, text: clean, korean })).request;
      if (r && forceAgent) this.agentRequests.add(r.id);
      this.log('▶ ' + clean, 'input');
      await this.refresh();
      void this.processQueue();
    })().catch((e) => Log.studio.error(`Studio: request not queued (${e?.message ?? e})`));
    return this.activeID ?? '';
  }

  private async processQueue() {
    if (this.queueRunning) return;
    this.queueRunning = true;
    try {
      for (;;) {
        const id = this.activeID;
        if (!id) break;
        const next = (await this.call<{ request: WorkRequestJSON | null }>('studio.nextQueued', { id })).request;
        if (!next) break;
        next.status = 'running';
        next.started = Date.now() / 1000 - 978_307_200;
        next.attempts += 1;
        await this.call('studio.update', { id, request: next });
        this.busy = true;
        await this.refresh();
        let outcome: StudioOutcome;
        try {
          outcome = await this.carryOut(next, id);
        } catch (e: any) {
          outcome = { ok: false, summary: String(e?.message ?? e), checks: [] };
        }
        next.status = outcome.ok ? 'done' : 'failed';
        next.summary = outcome.summary;
        next.checks = outcome.checks;
        next.version = outcome.version ?? null;
        next.finished = Date.now() / 1000 - 978_307_200;
        await this.call('studio.update', { id, request: next });
        this.log((outcome.ok ? '✓ ' : '✗ ') + outcome.summary, outcome.ok ? 'output' : 'error');
        this.busy = false;
        await this.refresh();
        this.onFinished?.(next.korean, outcome, this.previewFile ? this.shareLink : null);
      }
    } finally {
      this.queueRunning = false;
      this.busy = false;
      this.onChange?.();
    }
  }

  /** Build a new product from the request, or apply it to the product already here: tested templates
   *  first, the coding agent for everything else (and for code Kyora did not make). */
  private async carryOut(r: WorkRequestJSON, id: string): Promise<StudioOutcome> {
    const ws = this.workspaces.find((w) => w.id === id);
    const existing = ws?.product ?? null;
    const forced = this.agentRequests.delete(r.id);
    let brief = await this.core.call<any>('program.parse', { text: r.text });
    let old: any = null;
    try { old = existing?.brief ? JSON.parse(existing.brief) : null; } catch { old = null; }
    if (old && (!brief.template || brief.template === old.template)) {
      // An adjustment of what is already here ("make the snake faster", "add a timer").
      brief = await this.core.call<any>('program.refine', { old, edit: brief, editText: r.text });
    }
    // Imported, attached or agent-written code is changed by the agent, not replaced by a template.
    const foreign = !!existing && !old && this.files.length > 0;
    const build = (await this.core.call<{ build: Build | null }>('program.build', { brief })).build;
    if ((forced || foreign || !build) && this.agent.isAvailable) return this.agentWork(r, id, existing, brief);
    if (!build) {
      const what = brief.template ?? brief.kind;
      return {
        ok: false, checks: [],
        summary: r.korean
          ? `아직 '${what}'(을)를 만드는 검증된 템플릿이 없고, 코딩 에이전트에는 이 PC의 언어 모델이 필요합니다 (첫 실행 다운로드가 끝나면 켜집니다). 그동안 터미널에서 파일을 직접 편집할 수 있습니다.`
          : `I have no tested template for '${what}' yet, and the coding agent needs this PC's language model (it starts once the first-boot download finishes). Meanwhile the files can be edited in the terminal.`,
      };
    }
    for (const [p, content] of Object.entries(build.files)) await this.call('studio.write', { id, path: p, text: content });
    const product: ProductJSON = {
      kind: build.kind, title: build.title, entry: build.entry, template: build.template, brief: JSON.stringify(brief),
      stack: 'html', origin: existing?.origin ?? 'generated',
    };
    await this.call('studio.setProduct', { id, product });
    const version = await this.call<{ number: number }>('studio.snapshot', { id, summary: r.text, requestID: r.id });
    await this.refresh();
    const entryFile = await this.realPath(id, build.entry);
    const checks = entryFile ? await checkPage(entryFile) : [];
    await this.showPreview(id);
    const failed = checks.filter((c) => c.startsWith('✗'));
    const made = r.korean ? `${build.title} 완성 (버전 ${version.number})` : `${build.title} is ready (version ${version.number})`;
    const missing = build.unhandled.length ? (r.korean ? ' · 아직 없는 것: ' : ' · not included yet: ') + build.unhandled.join(', ') : '';
    return { ok: !failed.length, summary: made + missing, checks, version: version.number };
  }

  /** The coding agent writes or changes the files, runs the product and repairs what fails. */
  private async agentWork(r: WorkRequestJSON, id: string, existing: ProductJSON | null, brief: any): Promise<StudioOutcome> {
    this.log(r.korean ? '코딩 에이전트가 작업합니다 (이 PC의 언어 모델)…' : "The coding agent is at work (this PC's language model)…");
    const result = await this.agent.run(r.text, r.korean, this.workspace(id), existing?.entry ?? null, (line) => this.log(line));
    if (result.rounds === 0) return { ok: false, summary: result.summary, checks: [] };
    await this.refresh();
    const files = this.files;
    const product: ProductJSON = existing ? { ...existing } : { kind: brief.kind ?? 'app', title: brief.title ?? (r.korean ? '새 프로그램' : 'New program'), origin: 'agent' };
    const entryMissing = !product.entry || !files.includes(product.entry);
    if (entryMissing) product.entry = files.includes('/index.html') ? '/index.html' : files.find((f) => /\.html?$/i.test(f)) ?? files[0] ?? null;
    product.brief = null;
    product.template = null;
    await this.call('studio.setProduct', { id, product });
    const version = await this.call<{ number: number }>('studio.snapshot', { id, summary: r.text, requestID: r.id }).catch(() => null);
    await this.refresh();
    await this.showPreview(id);
    let tail = '';
    if (version) tail = r.korean ? ` (버전 ${version.number}, ${result.rounds}회 시도)` : ` (version ${version.number}, ${result.rounds} round${result.rounds === 1 ? '' : 's'})`;
    return { ok: result.ok, summary: result.summary + tail, checks: result.checks, version: version?.number ?? null };
  }

  /** The coding agent's view of a workspace. */
  private workspace(id: string): AgentWorkspace {
    return {
      files: async () => (await this.call<StateJSON>('studio.state')).files,
      read: async (p) => (await this.call<{ text: string | null }>('studio.read', { id, path: p })).text,
      size: async (p) => { const f = await this.realPath(id, p); try { return f ? fs.statSync(f).size : 0; } catch { return 0; } },
      apply: (edits: CodeEditJSON[]) => this.call<{ applied: string[]; failed: string[] }>('edits.apply', { id, edits }),
      verify: async (page) => { const f = await this.realPath(id, page); return f ? checkPage(f) : []; },
    };
  }

  private async realPath(id: string, p: string): Promise<string | null> {
    return (await this.call<{ text: string | null }>('studio.url', { id, path: p })).text;
  }

  // MARK: Preview, links and files ----------------------------------------------------------------------

  async showPreview(id: string | null = this.activeID) {
    const ws = this.workspaces.find((w) => w.id === id);
    if (!id || !ws) return;
    const entry = ws.product?.entry ?? '/index.html';
    if (!/\.html?$/i.test(entry) || !(await this.call<{ value: boolean }>('studio.exists', { id, path: entry })).value) return;
    this.previewFile = await this.realPath(id, entry);
    this.previewReload++;
    const root = (await this.call<StateJSON>('studio.state')).root;
    const link = root ? await this.server.serve(root) : null;
    if (link) this.shareLink = link + entry.replace(/^\//, '');
    this.onChange?.();
  }

  /** Package the active product as a file (zip, exe, app, sh or single html) and offer it. */
  async deliver(format: string) {
    const id = this.activeID;
    if (!id) return;
    const title = this.active?.product?.title ?? this.active?.name ?? 'product';
    const safe = (await this.core.call<{ value: string }>('program.sanitizedName', { text: title.replace(/ /g, '-') })).value;
    const ext = format === 'app' ? 'app.zip' : format;
    const out = `/dist/${safe}.${ext}`;
    await this.run(`pack ${format} / -o ${quote(out)}`);
    if ((await this.call<{ value: boolean }>('studio.exists', { id, path: out })).value) {
      const file = await this.realPath(id, out);
      if (file) { this.delivery = { file, title: path.basename(out) }; this.onChange?.(); }
    }
  }

  /** Offer a workspace file to save or send. False when it does not exist. */
  private async deliverFile(p: string): Promise<boolean> {
    const id = this.activeID;
    if (!id || !(await this.call<{ value: boolean }>('studio.exists', { id, path: p })).value) return false;
    const file = await this.realPath(id, p);
    if (!file) return false;
    this.delivery = { file, title: path.basename(p) };
    Log.studio.info(`Studio: delivered ${path.basename(p)}`);
    this.onChange?.();
    return true;
  }

  /** Files sent to Kyora with a request for work: copied into the active workspace, then patched (ROM +
   *  IPS/BPS/UPS), converted ("to json", "into an exe"), inspected, or the request is queued. */
  async importAttachments(paths: string[], instruction: string, korean: boolean): Promise<string> {
    await this.open();
    const id = this.activeID;
    if (!id) return '';
    const imported: string[] = [];
    for (const p of paths) {
      try {
        const data = new Uint8Array(fs.readFileSync(p));
        imported.push(...(await this.call<{ paths: string[] }>('studio.importFile', { id, name: path.basename(p), data, unpack: false })).paths);
      } catch { /* that one could not be read */ }
    }
    await this.refresh();
    const first = imported[0];
    if (!first) return korean ? '파일을 작업 공간에 넣지 못했습니다.' : "I couldn't bring the files into the workspace, sir.";
    for (const p of imported) this.log(`imported ${p}`, 'output');
    const names = imported.map((p) => path.posix.basename(p)).join(', ');
    if (!this.active?.product) {
      await this.call('studio.setProduct', { id, product: { kind: 'file', title: path.posix.basename(first).replace(/\.[^.]+$/, ''), entry: first, origin: `attached: ${names}` } });
      await this.refresh();
    }
    const ext = (p: string) => path.posix.extname(p).slice(1).toLowerCase();
    // A ROM and its patch: apply it.
    const patch = imported.find((p) => ['ips', 'bps', 'ups'].includes(ext(p)));
    const rom = patch ? imported.find((p) => p !== patch) : undefined;
    if (patch && rom) {
      const out = rom.replace(/\.[^./]+$/, '') + '-patched.' + ext(rom);
      await this.run(`${ext(patch)} apply ${quote(patch)} ${quote(rom)} ${quote(out)}`);
      if (await this.deliverFile(out)) {
        return korean ? `패치를 적용했습니다: ${path.posix.basename(out)}. 스튜디오에서 저장하거나 보낼 수 있습니다.` : `Patched, sir: ${path.posix.basename(out)}. You can save or send it from the studio.`;
      }
      return korean ? '패치를 적용하지 못했습니다. 터미널에 이유가 있습니다.' : "The patch didn't apply, sir. The terminal shows why.";
    }
    // "convert this to json", "turn it into an exe", "json으로 바꿔줘".
    const format = await this.core.attachTargetFormat(instruction);
    if (format) {
      const before = new Set(this.files);
      await this.run(`convert ${quote(first)} --to ${format}`);
      const made = this.files.filter((f) => !before.has(f)).sort();
      if (made[0] && await this.deliverFile(made[0])) {
        if (/\.html$/i.test(made[0])) await this.showPreview(id);
        return korean ? `변환했습니다: ${path.posix.basename(made[0])}. 스튜디오에서 저장하거나 보낼 수 있습니다.` : `Converted, sir: ${path.posix.basename(made[0])}. You can save or send it from the studio.`;
      }
      return korean ? `${format} 형식으로 변환하지 못했습니다. 터미널에 이유가 있습니다.` : `I couldn't convert it to ${format}, sir. The terminal shows why.`;
    }
    if (!instruction.trim()) {
      for (const p of imported) await this.run(`inspect ${quote(p)}`);
      return korean ? `${names}을(를) 스튜디오에 넣고 분석했습니다. 자세한 내용은 터미널에 있습니다.` : `I've put ${names} into the studio and inspected it, sir. The details are in the terminal.`;
    }
    this.request(instruction + (korean ? ` (첨부 파일: ${names})` : ` (attached: ${names})`), korean, true);
    return korean ? `${names}을(를) 스튜디오에 넣고 요청을 대기열에 추가했습니다.` : `I've put ${names} into the studio and queued your request, sir.`;
  }

  /** Bring a file the user picked into the active workspace (then inspect it). */
  async importFile(file: string) {
    await this.open();
    const id = this.activeID;
    if (!id) return;
    try {
      const data = new Uint8Array(fs.readFileSync(file));
      const name = path.basename(file);
      const paths = (await this.call<{ paths: string[] }>('studio.importFile', { id, name, data, unpack: false })).paths;
      this.log(`imported ${name} (${data.length} bytes)`, 'output');
      if (!this.active?.product) {
        await this.call('studio.setProduct', { id, product: { kind: 'file', title: name.replace(/\.[^.]+$/, ''), entry: paths[0] ?? null, origin: `imported: ${name}` } });
      }
      await this.refresh();
      if (paths[0]) await this.run(`inspect ${quote(paths[0])}`);
    } catch (e: any) {
      this.log(String(e?.message ?? e), 'error');
    }
  }

  /** "Make the button bigger" with a product open (Core StudioRouting.isStudioWork). */
  async isStudioWork(text: string, _parsed: GrammarResult): Promise<boolean> {
    return (await this.core.call<{ value: boolean }>('program.isStudioWork', { text })).value;
  }

  // MARK: What the shell asks the app (StudioHost) ------------------------------------------------------

  private async perform(p: { kind: string; path: string; file?: string | null; args: string[]; stdin: string; workspace: string }) {
    const ok = (text: string) => ({ stdout: text.endsWith('\n') || !text ? text : text + '\n', stderr: '', status: 0 });
    const fail = (text: string, status = 1) => ({ stdout: '', stderr: text, status });
    switch (p.kind) {
      case 'js': return p.file ? this.runJavaScript(p.file, p.path, p.args, p.stdin) : fail(`node: cannot read ${p.path}`);
      case 'python': return fail("python: Python runs in the browser through Pyodide; open an .html page that loads Pyodide and use 'preview'", 127);
      case 'preview': case 'open': case 'edit':
        if (!p.file || !fs.existsSync(p.file)) return fail(`${p.kind}: ${p.path} not found`);
        this.previewFile = p.file;
        this.previewReload++;
        this.onChange?.();
        return ok(`showing ${p.path} in the Preview tab`);
      case 'serve': case 'share': {
        if (!p.file || !fs.existsSync(p.file)) return fail(`${p.kind}: ${p.path} not found`);
        const isDir = fs.statSync(p.file).isDirectory();
        const link = await this.server.serve(isDir ? p.file : path.dirname(p.file));
        if (!link) return fail(`${p.kind}: could not open a port`);
        return ok(`${link}${isDir ? '' : path.basename(p.file)}\nOpen it on any device on the same Wi-Fi while Kyora is running.`);
      }
      case 'verify': {
        if (!p.file || !fs.existsSync(p.file)) return fail(`verify: ${p.path} not found`);
        const checks = await checkPage(p.file);
        const text = checks.join('\n');
        return checks.some((c) => c.startsWith('✗')) ? { stdout: text + '\n', stderr: '', status: 1 } : ok(text);
      }
      default: return null;
    }
  }

  /** Run a script like `node file.js`: console output, argv and stdin, in a fresh context with a time limit. */
  private runJavaScript(file: string, virtualPath: string, args: string[], stdin: string) {
    let code: string;
    try { code = fs.readFileSync(file, 'utf8'); } catch { return { stdout: '', stderr: `node: cannot read ${virtualPath}`, status: 1 }; }
    const lines: string[] = [];
    let error = '';
    const log = (...parts: unknown[]) => lines.push(parts.map((x) => (typeof x === 'string' ? x : String(x))).join(' '));
    const sandbox = { console: { log, info: log, warn: log, error: log, debug: log }, process: { argv: ['node', virtualPath, ...args], stdin } };
    const began = Date.now();
    try {
      const value = vm.runInNewContext(code, sandbox, { timeout: 10_000, filename: virtualPath });
      if (value !== undefined && value !== null && !lines.length) lines.push(String(value));
    } catch (e: any) {
      error = String(e?.message ?? e);
    }
    Log.studio.info(`Studio: ran a script in ${((Date.now() - began) / 1000).toFixed(2)}s`);
    return { stdout: lines.length ? lines.join('\n') + '\n' : '', stderr: error, status: error ? 1 : 0 };
  }

  private async agentCall(p: { request: string; workspace: string }) {
    const request = String(p?.request ?? '');
    const korean = /[가-힣]/.test(request) && (request.match(/[가-힣]/g)?.length ?? 0) / Math.max(1, request.replace(/\s/g, '').length) > 0.3;
    if (request.startsWith('Explain what ')) {
      const answer = await this.agent.explain(request, this.workspace(p.workspace), korean);
      return answer.ok ? { stdout: answer.text + '\n', stderr: '', status: 0 } : { stdout: '', stderr: answer.text, status: 1 };
    }
    // Queued after the shell's command has finished (the store takes one call at a time).
    setImmediate(() => this.request(request, korean, true));
    return { stdout: korean ? '요청을 작업 대기열에 추가했습니다 (코딩 에이전트).\n' : 'Request queued for the coding agent.\n', stderr: '', status: 0 };
  }

  private async fetch(url: string): Promise<{ data: Uint8Array; mime: string | null }> {
    const res = await net.fetch(url);
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    return { data: new Uint8Array(await res.arrayBuffer()), mime: res.headers.get('content-type') };
  }

  /** Show a delivered file in the Explorer (to save or send it). */
  revealDelivery() { if (this.delivery) electronShell.showItemInFolder(this.delivery.file); }

  close() { this.server.stop(); }
}
