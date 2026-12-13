// Kyora's vibe-coding stats, measured on this PC (Studio/CodingStats.swift): the local language model
// writes every benchmark function itself, repairs it from the public examples only, and the hidden
// tests score it in a JavaScript engine (Node's, in a fresh context per program). Nothing is estimated,
// borrowed or written in by hand, and no cloud model runs, so no comparison with one is shown. The
// tasks, prompts, repair rules and scoring are the original Core's (CodingBench).
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import type { CoreAPI } from '../core/CoreAPI';
import type { LlamaServer } from '../llm/LlamaServer';
import { JarvisPaths } from '../paths';
import { Log } from '../support/log';

interface BenchCase { args: string; expected: string }
export interface BenchTask { id: string; tier: 'easy' | 'medium' | 'hard'; function: string; signature: string; prompt: string; examples: BenchCase[]; tests: BenchCase[]; banned: string[] }
interface BenchInfo { version: number; repairRounds: number; temperatures: number[]; freshStartRound: number; instructions: string; tasks: BenchTask[]; probe: BenchTask }
interface CaseReport { passed: boolean[]; failure: string | null; allPassed: boolean }
export interface TaskResult { id: string; tier: string; passed: boolean; firstTry: boolean; testsPassed: number; testsTotal: number; answers: number; seconds: number; note: string }
export interface BenchRun { version: number; engine: string; date: string; results: TaskResult[] }

/** Answers to the bench (the original's 1,200 tokens; the PC's model writes at the length it needs). */
const ANSWER_TOKENS = 2_048;

/** One test program in a fresh JavaScript context; it evaluates to a JSON report string (its loops are
 *  guarded by the Core, and a time limit stops anything else). */
export function evaluateProgram(program: string): string | null {
  try {
    const value = vm.runInNewContext(program, Object.create(null), { timeout: 10_000 });
    return typeof value === 'string' ? value : null;
  } catch {
    return null;
  }
}

export class CodingStats {
  history: BenchRun[] = [];
  running = false;
  done = 0;
  current = '';
  message = '';
  onChange?: () => void;
  private cancelled = false;
  private info?: BenchInfo;

  constructor(private readonly core: CoreAPI, private readonly llama: () => LlamaServer | null, private readonly modelName: () => string) {
    try { this.history = JSON.parse(fs.readFileSync(CodingStats.file(), 'utf8')) as BenchRun[]; } catch { this.history = []; }
  }

  static file(): string { return path.join(JarvisPaths.stats, 'coding-bench.json'); }

  get last(): BenchRun | null { return this.history.length ? this.history[this.history.length - 1] : null; }
  get total(): number { return this.info?.tasks.length ?? 24; }

  /** The model the benchmark runs on (null without one). */
  engine(): string | null { return this.llama()?.ready ? `${this.modelName()} (local, this PC)` : null; }

  private async bench(): Promise<BenchInfo> {
    this.info ??= await this.core.call<BenchInfo>('bench.info', {});
    return this.info;
  }

  private async score(task: BenchTask, code: string, cases: 'tests' | 'examples'): Promise<CaseReport> {
    const p = await this.core.call<{ program: string | null; broken: string | null; count: number }>('bench.program', { task, code, cases });
    if (!p.program) return { passed: new Array(p.count).fill(false), failure: p.broken, allPassed: false };
    return this.core.call<CaseReport>('bench.report', { text: evaluateProgram(p.program), count: p.count });
  }

  /** CodingBench.scorerWorks: a right answer passes, a wrong one fails, an endless loop stops. */
  async scorerWorks(): Promise<boolean> {
    const { probe } = await this.bench();
    const right = (await this.score(probe, 'function add(a, b) { return a + b; }', 'tests')).allPassed;
    const wrong = (await this.score(probe, 'function add(a, b) { return a - b; }', 'tests')).allPassed;
    const loop = await this.score(probe, 'function add(a, b) { while (true) {} }', 'tests');
    return right && !wrong && !loop.allPassed && !!loop.failure?.includes('loop limit');
  }

  private async ask(prompt: string, temperature: number, instructions: string): Promise<string | null> {
    const llama = this.llama();
    if (!llama?.ready) return null;
    try {
      const r = await llama.chat({
        messages: [{ role: 'system', content: instructions }, { role: 'user', content: prompt }],
        temperature, max_tokens: ANSWER_TOKENS, chat_template_kwargs: { enable_thinking: false },
      }, AbortSignal.timeout(Math.ceil(llama.deadline(90, ANSWER_TOKENS)) * 1000));
      return r.content;
    } catch (e: any) {
      Log.studio.error(`Coding stats: model error ${e?.message ?? e}`);
      return null;
    }
  }

  /** CodingBench.solve: ask, check on the examples, repair from the examples, then score on the hidden tests. */
  async solve(task: BenchTask): Promise<TaskResult> {
    const info = await this.bench();
    const started = Date.now();
    let code = '', answers = 0, firstTry = false, note = '';
    let previous: string | null = null, failure: string | null = null;
    for (let round = 0; round <= info.repairRounds; round++) {
      const fresh = round === info.freshStartRound;
      const temperature = info.temperatures[Math.min(round, info.temperatures.length - 1)];
      const prompt = (await this.core.call<{ value: string }>('bench.prompt', { task, previous: previous ?? undefined, failure: failure ?? undefined, fresh })).value;
      const answer = await this.ask(prompt, temperature, info.instructions);
      if (answer === null) { note = 'the model gave no answer'; break; }
      answers++;
      code = (await this.core.call<{ value: string }>('bench.extract', { answer })).value;
      const examples = await this.score(task, code, 'examples');
      if (round === 0) firstTry = (await this.score(task, code, 'tests')).allPassed;
      if (examples.allPassed) break;
      previous = code;
      failure = examples.failure ?? 'it fails an example';
    }
    const final = code ? await this.score(task, code, 'tests') : { passed: new Array(task.tests.length).fill(false), failure: note, allPassed: false };
    if (!note) note = final.allPassed ? '' : (final.failure ?? '');
    return {
      id: task.id, tier: task.tier, passed: final.allPassed, firstTry, testsPassed: final.passed.filter(Boolean).length,
      testsTotal: task.tests.length, answers, seconds: (Date.now() - started) / 1000, note,
    };
  }

  /** Measure once (all 24 tasks); only a complete measurement is kept. */
  async measure(korean: boolean): Promise<void> {
    if (this.running) return;
    const engine = this.engine();
    if (!engine) {
      this.message = korean ? '이 PC의 언어 모델이 아직 없어 측정할 수 없습니다 (첫 실행 다운로드가 끝나면 측정할 수 있습니다).'
        : "There's no language model on this PC yet to measure (it can be measured once the first-boot download finishes).";
      this.onChange?.();
      return;
    }
    if (!(await this.scorerWorks())) {
      this.message = korean ? '채점기 자체 점검에 실패해 측정하지 않았습니다.' : 'The scorer failed its own check, so nothing was measured.';
      Log.studio.error('Coding stats: scorer self-check failed');
      this.onChange?.();
      return;
    }
    const info = await this.bench();
    this.running = true;
    this.cancelled = false;
    this.done = 0;
    this.message = '';
    this.onChange?.();
    const results: TaskResult[] = [];
    for (const task of info.tasks) {
      if (this.cancelled) break;
      this.current = task.id;
      this.onChange?.();
      const r = await this.solve(task);
      results.push(r);
      this.done = results.length;
      Log.studio.info(`Coding stats: ${task.id} ${r.passed ? 'pass' : 'fail'} (${r.testsPassed}/${r.testsTotal})`);
      this.onChange?.();
    }
    this.running = false;
    this.current = '';
    if (results.length !== info.tasks.length) {
      this.message = korean ? '측정을 멈췄습니다 (완료된 측정만 기록합니다).' : 'Stopped (only complete measurements are kept).';
      this.onChange?.();
      return;
    }
    this.history.push({ version: info.version, engine, date: new Date().toISOString(), results });
    if (this.history.length > 12) this.history.splice(0, this.history.length - 12);
    fs.mkdirSync(path.dirname(CodingStats.file()), { recursive: true });
    fs.writeFileSync(CodingStats.file() + '.tmp', JSON.stringify(this.history, null, 2));
    fs.renameSync(CodingStats.file() + '.tmp', CodingStats.file());
    Log.studio.info(`Coding stats: ${results.filter((r) => r.passed).length}/${results.length} passed on ${engine}`);
    this.onChange?.();
  }

  cancel() { this.cancelled = true; }
}
