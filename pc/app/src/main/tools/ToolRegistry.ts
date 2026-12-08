// Entry point for tool calls coming from the language model (Tools/ToolRegistry.swift). Every call
// is timed and recorded (tool call log → explanations, history, brain feedback).
import type { JarvisController } from '../agent/JarvisController';
import { ToolCallLog } from '../llm/LocalLLMEngine';

export class ToolRegistry {
  static readonly shared = new ToolRegistry();
  controller?: JarvisController;
  readonly log = new ToolCallLog();

  /** Invoke a tool by name with string arguments; returns text for the model. */
  async invoke(name: string, args: Record<string, string>): Promise<string> {
    const start = new Date();
    const [success, text] = await this.execute(name, args);
    const argsText = Object.entries(args).map(([k, v]) => `${k}=${v}`).sort().join(', ');
    this.log.append({ name, arguments: argsText, result: text.slice(0, 500), success, duration: (Date.now() - start.getTime()) / 1000 });
    const c = this.controller;
    if (c?.currentRunID) {
      c.records.logStep(c.currentRunID, this.log.calls.length, name, name, argsText, text.slice(0, 2000),
        success ? 'succeeded' : 'failed', start, new Date(), success ? null : text);
    }
    return success ? text : `FAILED: ${text}`;
  }

  private async execute(name: string, args: Record<string, string>): Promise<[boolean, string]> {
    const c = this.controller;
    if (!c) return [false, 'Kyora is not ready.'];
    switch (name) {
      case 'run_command': {
        const phrase = args.command ?? '';
        const parsed = await c.core.parse(phrase);
        if (!parsed.commands.length) return [false, `No built-in function matches “${phrase}”.`];
        const lines: string[] = [];
        let ok = true;
        for (const command of parsed.commands) {
          const outcome = await c.executor.execute(command, parsed.language, c.currentRunID);
          ok = ok && outcome.success;
          lines.push(`${command.intent}: ${outcome.success ? 'done' : 'failed'} ${outcome.detail ?? ''}`);
        }
        return [ok, lines.join('\n')];
      }
      case 'web_search': {
        const results = await c.web.search(args.query ?? '');
        if (!results.length) return [false, 'No results (the web may be unreachable).'];
        c.showPanel('browser');
        return [true, results.map((r, i) => `${i + 1}. ${r.title} — ${r.url}\n${r.snippet}`).join('\n')];
      }
      case 'read_page': {
        const text = await c.web.readPage(args.url);
        return text ? [true, text] : [false, 'The page had no readable text.'];
      }
      case 'calendar':
        return c.personal.calendar(args.action ?? 'list', args.title ?? '', args.start ?? '', parseInt(args.minutes ?? '60', 10) || 60);
      case 'reminders':
        return c.personal.reminders(args.action ?? 'list', args.title ?? '', args.due ?? '');
      case 'contacts': {
        const matches = await c.personal.lookupContact(args.name ?? '');
        if (!matches.length) return [false, 'No matching contact (or contacts access denied).'];
        return [true, matches.map((m) => `${m.name}: ${m.phones.join(', ')} ${m.emails.join(', ')}`).join('\n')];
      }
      case 'memory': {
        const text = args.text ?? '';
        if (args.action === 'remember') {
          await c.core.remember(c.brain, text, 'fact', 0.8);
          return [true, 'Remembered.'];
        }
        const recalled = (await c.core.recall(c.brain, text, 4)).filter((r) => r.score > 0.1);
        return [true, recalled.length ? recalled.map((r) => r.episode.text).join('\n') : 'Nothing relevant is stored.'];
      }
      case 'files':
        return c.personal.files(args.action ?? 'list', args.filename ?? '', args.content ?? '', c.currentRunID);
      default:
        return [false, `Unknown tool ${name}.`];
    }
  }
}
