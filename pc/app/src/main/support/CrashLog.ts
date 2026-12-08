// Records why the app died, so the next launch can say it in the chat (Support/CrashLog.swift).
// Here: uncaught exceptions and unhandled rejections in the main process, crashes of the renderer
// and GPU processes, and the last breadcrumb — a short note of what Kyora was doing.
import fs from 'node:fs';
import path from 'node:path';
import { JarvisPaths } from '../paths';

let crumb = '';
let mainStep = '';
let installed = false;
let previous: string | null = null;

function logsFile(name: string) { return path.join(JarvisPaths.logs, name); }

export const CrashLog = {
  get fileURL() { return logsFile('last-crash.txt'); },
  /** What ended the previous session, read at launch (null if it ended normally). */
  get previousReport(): string | null { return previous; },
  /** Note what the app is about to do (cheap; call before risky platform work). */
  breadcrumb(text: string, step = true) {
    crumb = text.slice(0, 160);
    if (step) mainStep = crumb;
    this.mirror?.(crumb);
  },
  /** Copies each breadcrumb where the stall watchdog can read it while the main thread is stuck. */
  mirror: null as ((text: string) => void) | null,
  get lastBreadcrumb() { return crumb; },
  get lastMainStep() { return mainStep; },

  /** Call once at launch: keeps the previous report (also as Logs/previous-crash.txt), then arms the recorders. */
  install() {
    if (installed) return;
    installed = true;
    try {
      const text = fs.readFileSync(this.fileURL, 'utf8').trim();
      fs.rmSync(this.fileURL, { force: true });
      if (text) previous = text;
    } catch { /* ended normally */ }
    if (previous) { try { fs.writeFileSync(logsFile('previous-crash.txt'), previous); } catch { /* ignore */ } }
    process.on('uncaughtException', (e) => {
      this.write(`Uncaught exception ${e?.name ?? 'Error'}: ${e?.message ?? e}\nWhile: ${crumb}\n${e?.stack ?? ''}\n`);
    });
    process.on('unhandledRejection', (e: any) => {
      // Logged (not fatal): a forgotten await must never take Kyora down.
      try { fs.appendFileSync(logsFile('stderr.txt'), `${new Date().toISOString()} Unhandled rejection: ${e?.stack ?? e}\nWhile: ${crumb}\n`); } catch { /* ignore */ }
    });
  },

  /** A crash of a renderer or helper process (the app itself goes on). */
  noteProcessCrash(what: string, reason: string) {
    try { fs.appendFileSync(logsFile('stderr.txt'), `${new Date().toISOString()} ${what} ended: ${reason}\nWhile: ${crumb}\n`); } catch { /* ignore */ }
  },

  write(text: string) {
    try { fs.writeFileSync(this.fileURL, text); } catch { /* ignore */ }
  },

  /** A clean shutdown leaves no report. */
  clear() { try { fs.rmSync(this.fileURL, { force: true }); } catch { /* ignore */ } },
};
