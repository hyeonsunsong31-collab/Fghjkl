// The studio on the original Core: workspaces, the program library's tested templates, the Kyora shell
// (with the app answering what the shell cannot do itself), the coding agent's edits and the coding
// bench's prompts, programs and reports (scored here with Node's own JavaScript engine).
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { KyoraCore } from '../src/main/core/KyoraCore';

const here = path.dirname(fileURLToPath(import.meta.url));
const exe = process.env.KYORA_CORE
  ?? path.resolve(here, '../../core-host/.stage/.build/release', process.platform === 'win32' ? 'kyora-core.exe' : 'kyora-core');
const available = fs.existsSync(exe);

describe.skipIf(!available)('the studio in the core', () => {
  const core = new KyoraCore(exe);
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'kyora-studio-'));
  let id = '';
  const performed: { kind: string; path: string }[] = [];
  beforeAll(async () => {
    await core.start();
    // What the shell asks the app (StudioHost.perform): run JavaScript, show or check a page…
    core.handle('host.perform', async (p: any) => {
      performed.push({ kind: p.kind, path: p.path });
      if (p.kind === 'js') {
        const lines: string[] = [];
        vm.runInNewContext(fs.readFileSync(p.file, 'utf8'), { console: { log: (...a: unknown[]) => lines.push(a.join(' ')) } }, { timeout: 2000 });
        return { stdout: lines.join('\n') + '\n', stderr: '', status: 0 };
      }
      return { stdout: `showing ${p.path}`, stderr: '', status: 0 };
    });
    core.handle('host.agent', async (p: any) => ({ stdout: `queued: ${p.request}`, stderr: '', status: 0 }));
    const state = await core.call<any>('studio.open', { root });
    id = state.activeID;
  }, 30_000);
  afterAll(async () => { await core.stop(); fs.rmSync(root, { recursive: true, force: true }); });

  it('starts with a workspace, and makes, renames and deletes others', async () => {
    let s = await core.call<any>('studio.state', {});
    expect(s.workspaces.map((w: any) => w.name)).toEqual(['Workspace 1']);
    s = await core.call<any>('studio.create', { name: '' });
    expect(s.workspaces).toHaveLength(2);
    const second = s.activeID;
    s = await core.call<any>('studio.rename', { id: second, name: 'Games' });
    expect(s.workspaces.find((w: any) => w.id === second).name).toBe('Games');
    s = await core.call<any>('studio.delete', { id: second });
    expect(s.workspaces).toHaveLength(1);
    expect(s.activeID).toBe(id);
  });

  it('builds a snake game from the tested templates and adjusts it', async () => {
    const brief = await core.call<any>('program.parse', { text: 'make a snake game' });
    expect(brief.template).toBeTruthy();
    const { build } = await core.call<any>('program.build', { brief });
    expect(build.entry).toBe('/index.html');
    for (const [p, text] of Object.entries(build.files)) await core.call('studio.write', { id, path: p, text });
    await core.call('studio.setProduct', { id, product: { kind: build.kind, title: build.title, entry: build.entry, template: build.template, brief: JSON.stringify(brief), stack: 'html', origin: 'generated' } });
    const v1 = await core.call<any>('studio.snapshot', { id, summary: 'make a snake game' });
    expect(v1.number).toBe(1);
    const edit = await core.call<any>('program.parse', { text: 'make the snake faster' });
    const refined = await core.call<any>('program.refine', { old: brief, edit, editText: 'make the snake faster' });
    expect(refined.template).toBe(brief.template);
    const s = await core.call<any>('studio.state', {});
    expect(s.files).toContain('/index.html');
    expect(fs.existsSync(path.join(s.root, 'index.html'))).toBe(true);
  });

  it('queues requests in order', async () => {
    const a = (await core.call<any>('studio.enqueue', { id, text: 'add a timer', korean: false })).request;
    await core.call('studio.enqueue', { id, text: '점수판 추가해', korean: true });
    const next = (await core.call<any>('studio.nextQueued', { id })).request;
    expect(next.id).toBe(a.id);
    await core.call('studio.update', { id, request: { ...next, status: 'done', summary: 'ok' } });
    expect((await core.call<any>('studio.nextQueued', { id })).request.text).toBe('점수판 추가해');
  });

  it('runs the Kyora shell, which asks the app to run JavaScript', async () => {
    let r = await core.call<any>('shell.run', { id, line: 'echo "console.log(6 * 7)" > hello.js' });
    expect(r.status).toBe(0);
    r = await core.call<any>('shell.run', { id, line: 'ls' });
    expect(r.combined).toContain('hello.js');
    r = await core.call<any>('shell.run', { id, line: 'node hello.js' });
    expect(r.stdout.trim()).toBe('42');
    expect(performed.some((x) => x.kind === 'js')).toBe(true);
    r = await core.call<any>('shell.run', { id, line: 'pack zip / -o /dist/snake.zip' });
    expect(r.status).toBe(0);
    expect((await core.call<any>('studio.exists', { id, path: '/dist/snake.zip' })).value).toBe(true);
  });

  it("applies the coding agent's edits and reports the ones that do not fit", async () => {
    await core.call('studio.write', { id, path: '/app.js', text: 'const speed = 1;\nconsole.log(speed);\n' });
    const r = await core.call<any>('edits.apply', { id, edits: [
      { path: '/app.js', action: 'patch', search: 'const speed = 1;', replacement: 'const speed = 2;' },
      { path: '/app.js', action: 'patch', search: 'not in the file', replacement: 'x' },
      { path: '/notes.md', action: 'create', search: '', replacement: '# Notes\n' },
    ] });
    expect(r.applied.length).toBe(2);
    expect(r.failed.length).toBe(1);
    expect((await core.call<any>('studio.read', { id, path: '/app.js' })).text).toContain('const speed = 2;');
  });

  it("scores the coding bench's programs: a right answer passes, a wrong one fails, a loop stops", async () => {
    const info = await core.call<any>('bench.info', {});
    expect(info.tasks).toHaveLength(24);
    expect(info.temperatures).toEqual([0.2, 0.35, 0.5, 0.7, 0.5, 0.35]);
    const run = async (code: string) => {
      const p = await core.call<any>('bench.program', { task: info.probe, code, cases: 'tests' });
      let text: string | null = null;
      if (p.program) { try { text = String(vm.runInNewContext(p.program, {}, { timeout: 5000 })); } catch { text = null; } }
      return core.call<any>('bench.report', { text, count: p.count });
    };
    expect((await run('function add(a, b) { return a + b; }')).allPassed).toBe(true);
    expect((await run('function add(a, b) { return a - b; }')).allPassed).toBe(false);
    const loop = await run('function add(a, b) { while (true) {} }');
    expect(loop.allPassed).toBe(false);
    expect(loop.failure).toContain('loop limit');
    const prompt = (await core.call<any>('bench.prompt', { task: info.tasks[0] })).value;
    expect(prompt).toContain(info.tasks[0].signature);
    expect((await core.call<any>('bench.extract', { answer: '```js\nfunction f() {}\n```' })).value).toBe('function f() {}');
  });
});
