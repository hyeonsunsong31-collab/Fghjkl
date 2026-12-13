// The studio's coding agent (Studio/CodeAgent.swift), on the PC's local language model. Each round it
// reads the workspace, asks the model for file edits (GeneratedCodePlan, as JSON), applies them with the
// original Core's CodeEditApplier, runs the product, and feeds what failed into the next round — until
// everything works or the rounds run out (then it says exactly what still fails). Used when no tested
// template fits a request, and for "fix / modify this code".
//
// The rules are the original's (six rounds, temperature 0.2, "too long" handling, the files the prompt
// shows first); the PC's larger context lets it show more of the files (24,000 characters instead of
// 4,000) and write longer answers (4,096 tokens instead of 1,600), and its deadline grows with this PC's
// measured speed so a slower GPU is not cut off.
import type { LlamaServer } from '../llm/LlamaServer';
import { generateStructured } from '../llm/LocalLLMEngine';
import { Log } from '../support/log';

export interface AgentOutcome { ok: boolean; summary: string; checks: string[]; rounds: number }

/** What the coding agent needs from the studio: the workspace's files, edits, and running the product. */
export interface AgentWorkspace {
  files(): Promise<string[]>;
  read(path: string): Promise<string | null>;
  size(path: string): Promise<number>;
  apply(edits: CodeEditJSON[]): Promise<{ applied: string[]; failed: string[] }>;
  /** Open a page of the workspace and check it (PageProbe). */
  verify(page: string): Promise<string[]>;
}

export interface CodeEditJSON { path: string; action: string; search: string; replacement: string }
interface CodePlanJSON { summary: string; edits: CodeEditJSON[] }

/** GeneratedCodePlan (LLM/GenerableTypes.swift) as a JSON schema, in its field order. */
export const codePlanSchema = {
  type: 'object', additionalProperties: false,
  properties: {
    summary: { type: 'string', description: "One or two sentences: what you changed and why, in the user's language." },
    edits: {
      type: 'array', maxItems: 8, description: 'The file changes that do exactly what was asked and leave the product fully working.',
      items: {
        type: 'object', additionalProperties: false,
        properties: {
          path: { type: 'string', description: 'File path in the project, starting with /, e.g. /index.html' },
          action: { type: 'string', description: 'create (new file), replace (rewrite a small file completely), patch (change part of a file), or delete' },
          search: { type: 'string', description: 'For patch only: a few lines copied exactly from the current file, to be replaced. Empty otherwise.' },
          replacement: { type: 'string', description: 'For patch: the new lines. For create or replace: the complete file content. Empty for delete.' },
        },
        required: ['path', 'action', 'search', 'replacement'],
      },
    },
  },
  required: ['summary', 'edits'],
} as const;

/** What the next round is told when an answer could not be used (usually: it was cut off). */
export const TOO_LONG = 'Your previous answer could not be used, probably because it was too long. Make fewer and smaller edits ' +
  'this time: use patch with short search and replacement texts, and if the product is big, write the most important file ' +
  'first; the other files can be added in the next round.';

export const INSTRUCTIONS = "You are Kyora's on-device software engineer. Change the project files to do exactly what the user asks and make " +
  'sure the result really works: no placeholders, no TODO comments, no missing functions, no fake data unless asked. ' +
  'Web products are plain HTML, CSS and JavaScript that run offline in a browser (index.html is the entry). ' +
  'Keep files small and clear. Use "create" for a new file, "replace" to rewrite a small file completely, "patch" to ' +
  'change part of a big file (copy the search lines exactly from the file shown), and "delete" to remove a file.';

/** File excerpts shown to the model (the original's 4,000 characters, scaled to the PC's 16K context). */
const BUDGET = 24_000;
/** Answer length (the original's 1,600 tokens, scaled likewise). */
const MAX_TOKENS = 4_096;

/** Entry page first, then scripts, styles, data, the rest. */
export function rank(path: string): number {
  const lower = path.toLowerCase();
  if (lower === '/index.html') return 0;
  const ext = lower.includes('.') ? lower.slice(lower.lastIndexOf('.') + 1) : '';
  switch (ext) {
    case 'html': case 'htm': return 1;
    case 'js': case 'mjs': case 'ts': return 2;
    case 'css': return 3;
    case 'json': return 4;
    case 'py': case 'swift': case 'c': case 'cpp': case 'java': case 'go': case 'rs': case 'rb': case 'php': case 'cs': case 'kt': case 'lua': return 5;
    default: return 9;
  }
}

/** The request, the project's files (most relevant first, trimmed to `budget`) and the last problems. */
export async function makePrompt(request: string, ws: AgentWorkspace, problems: string[], budget: number, korean: boolean): Promise<string> {
  const paths = (await ws.files()).filter((p) => !p.startsWith('/dist/') && !p.startsWith('/.')).sort((a, b) => rank(a) - rank(b));
  const lines: string[] = [`Request: ${request}`, '', 'Files in the project:'];
  for (const p of paths.slice(0, 40)) lines.push(`${p} (${await ws.size(p)} bytes)`);
  if (!paths.length) lines.push('(none yet — create the product from scratch, starting with /index.html)');
  let left = budget;
  for (const p of paths) {
    if (left <= 200) break;
    if ((await ws.size(p)) >= 200_000) continue;
    const text = await ws.read(p);
    if (text === null) continue;
    const excerpt = text.length > left ? text.slice(0, left) + '\n… (rest of the file not shown)' : text;
    lines.push('', `=== ${p} ===`, excerpt);
    left -= excerpt.length;
  }
  if (problems.length) {
    lines.push('', 'Problems found when the product was run last time — fix them:');
    for (const p of problems.slice(0, 8)) lines.push(p);
  }
  lines.push('', korean ? 'Write the summary in Korean.' : 'Write the summary in English.');
  return lines.join('\n');
}

export class CodeAgent {
  constructor(private readonly llama: () => LlamaServer | null) {}

  get isAvailable(): boolean { return !!this.llama()?.ready; }

  static unavailableText(korean: boolean): string {
    return korean
      ? '코딩 에이전트에는 이 PC의 언어 모델이 필요합니다 (첫 실행 다운로드가 끝나면 켜집니다). 템플릿으로 만들 수 있는 것은 지금도 만들 수 있습니다.'
      : 'The coding agent needs this PC\'s language model (it starts once the first-boot download finishes). Template products can still be built.';
  }

  async run(request: string, korean: boolean, ws: AgentWorkspace, entry: string | null, log: (line: string) => void, maxRounds = 6): Promise<AgentOutcome> {
    const llama = this.llama();
    if (!llama?.ready) return { ok: false, summary: CodeAgent.unavailableText(korean), checks: [], rounds: 0 };
    let problems: string[] = [];
    let budget = BUDGET;
    let lastSummary = '';
    let lastChecks: string[] = [];
    for (let round = 1; round <= maxRounds; round++) {
      const prompt = await makePrompt(request, ws, problems, budget, korean);
      let plan: CodePlanJSON;
      try {
        // Whole seconds: AbortSignal.timeout takes an integer.
        const seconds = Math.ceil(llama.deadline(120, MAX_TOKENS, Math.round(prompt.length / 3)));
        plan = await generateStructured<CodePlanJSON>(llama, {
          instructions: INSTRUCTIONS, prompt, schemaName: 'GeneratedCodePlan', schema: codePlanSchema,
          temperature: 0.2, maxTokens: MAX_TOKENS, signal: AbortSignal.timeout(seconds * 1000),
        });
        if (!plan || !Array.isArray(plan.edits)) throw new Error('no plan');
      } catch (e: any) {
        const message = String(e?.message ?? e);
        // The context was too small for the files shown: show half as much next time.
        if (/context|too (long|large)|exceed/i.test(message)) budget = Math.max(4_800, Math.floor(budget / 2));
        problems = [TOO_LONG];
        log(`round ${round}: the model could not answer (${message})`);
        continue;
      }
      lastSummary = plan.summary ?? '';
      const applied = await ws.apply(plan.edits);
      log(`round ${round}: ` + (applied.applied.length ? applied.applied.join(', ') : 'no edits'));
      for (const f of applied.failed) log('  ✗ ' + f);
      const checks = await this.verify(ws, entry);
      lastChecks = checks;
      const failed = [...checks.filter((c) => c.startsWith('✗')), ...applied.failed.map((f) => '✗ ' + f)];
      if (!failed.length && applied.applied.length) {
        Log.studio.info(`Code agent: done in ${round} round(s)`);
        return { ok: true, summary: plan.summary, checks, rounds: round };
      }
      problems = failed.length ? failed : ['no file was changed; make the edits the request needs'];
    }
    Log.studio.error(`Code agent: still failing after ${maxRounds} rounds`);
    let summary = lastSummary ? lastSummary + ' ' : '';
    summary += korean ? '아직 해결되지 않은 문제: ' : 'Still failing: ';
    summary += problems.slice(0, 3).join('; ');
    return { ok: false, summary, checks: lastChecks, rounds: maxRounds };
  }

  /** Answer a question about the workspace's code ("explain game.js") without changing it. */
  async explain(question: string, ws: AgentWorkspace, korean: boolean): Promise<{ ok: boolean; text: string }> {
    const llama = this.llama();
    if (!llama?.ready) return { ok: false, text: korean ? '설명에는 이 PC의 언어 모델이 필요합니다.' : 'explain: needs the language model' };
    const prompt = (await makePrompt(question, ws, [], 20_000, korean)) + '\n\nAnswer the request in plain sentences; do not change any file.';
    try {
      const r = await llama.chat({
        messages: [{ role: 'system', content: 'You explain code clearly and briefly to the person who owns it.' }, { role: 'user', content: prompt }],
        temperature: 0.3, max_tokens: 1200, chat_template_kwargs: { enable_thinking: false },
      }, AbortSignal.timeout(Math.ceil(llama.deadline(60, 1200)) * 1000));
      return { ok: true, text: r.content.trim() };
    } catch (e: any) {
      return { ok: false, text: `explain: ${e?.message ?? e}` };
    }
  }

  /** Run what can be run: JSON files must parse, the web page must load without errors (and pass its self-test). */
  async verify(ws: AgentWorkspace, entry: string | null): Promise<string[]> {
    const checks: string[] = [];
    for (const p of await ws.files()) {
      if (!p.toLowerCase().endsWith('.json')) continue;
      const text = await ws.read(p);
      try { JSON.parse(text ?? ''); } catch { checks.push(`✗ ${p} is not valid JSON`); }
    }
    let page = '/index.html';
    if (entry && /\.html?$/i.test(entry)) page = entry;
    if ((await ws.files()).includes(page)) checks.push(...await ws.verify(page));
    return checks;
  }
}
