// Crash-loop protection (Support/StartupGuard.swift). Every launch writes the start-up step it is
// about to begin to Logs/startup.txt, at once and synchronously. When the previous launch of this
// build died before its start-up finished, this launch knows in which step: that step is skipped
// (at once when a crash report was written, otherwise after the second time for heavy steps), the
// chat says so, and everything else starts. The input check can switch the step back on.
import fs from 'node:fs';
import path from 'node:path';
import { JarvisPaths } from '../paths';
import { Defaults } from './Defaults';
import { CrashLog } from './CrashLog';
import { BUILD } from '../../shared/types';
import { Log } from './log';

const disabledKey = 'JarvisStartupDisabled';
const buildKey = 'JarvisStartupBuild';
const strikesKey = 'JarvisStartupStrikes';
/** Steps that load large models or data (the system may kill the app for memory there). */
const heavySteps = new Set(['brain memory', 'brain activity', 'voice model', 'deep think', 'language model']);

let begun = false;
let previousFailure: string | null = null;
let disabled = new Set<string>();
let current = 'launch';

function markerURL() { return path.join(JarvisPaths.logs, 'startup.txt'); }
function append(line: string) { try { fs.appendFileSync(markerURL(), line + '\n'); } catch { /* ignore */ } }

function ensureBegun() {
  if (begun) return;
  begun = true;
  CrashLog.install();
  const crashReported = CrashLog.previousReport != null;
  const build = BUILD;
  if (Defaults.string(buildKey) !== build) {
    Defaults.remove(disabledKey);
    Defaults.remove(strikesKey);
    Defaults.set(buildKey, build);
  }
  const steps = new Set<string>(Defaults.get<string[]>(disabledKey) ?? []);
  try {
    const lines = fs.readFileSync(markerURL(), 'utf8').split('\n').filter(Boolean);
    const last = lines[lines.length - 1];
    if (lines[0] === build && last && last !== 'done') previousFailure = last;
  } catch { /* first launch */ }
  // "launch" (before any step) and "running" (after the last one) name no step to skip.
  const failed = previousFailure;
  if (failed && failed !== 'launch' && failed !== 'running') {
    const strikes = Defaults.get<Record<string, number>>(strikesKey) ?? {};
    const count = (strikes[failed] ?? 0) + 1;
    strikes[failed] = count;
    Defaults.set(strikesKey, strikes);
    // Without a crash report the app was killed (memory, power) or closed by the user: only
    // steps heavy enough to be killed for are skipped, and only the second time.
    if (crashReported || (heavySteps.has(failed) && count >= 2)) steps.add(failed);
  }
  Defaults.set(disabledKey, [...steps].sort());
  disabled = steps;
  current = 'launch';
  try { fs.writeFileSync(markerURL(), `${build}\nlaunch\n`); } catch { /* ignore */ }
  if (previousFailure) Log.app.error(`Startup guard: the previous launch ended during ${previousFailure}; skipped now: ${[...steps].sort().join(', ')}`);
}

export const StartupGuard = {
  ensureBegun,
  get previousFailure() { ensureBegun(); return previousFailure; },
  get disabled(): Set<string> { ensureBegun(); return disabled; },
  get current() { return current; },
  /** Begin a start-up step: false when the step is switched off for this build. */
  run(name: string): boolean {
    ensureBegun();
    if (disabled.has(name)) { Log.app.error(`Startup guard: skipping ${name}`); return false; }
    this.step(name);
    return true;
  },
  /** Note the step about to start (on disk before it runs). */
  step(name: string) {
    ensureBegun();
    current = name;
    CrashLog.breadcrumb('startup: ' + name);
    append(name);
    // CI only (KYORA_CRASH_TEST="brain activity"): end the app in this step, to check that the
    // next launch skips it and says so.
    if (process.env.KYORA_CRASH_TEST === name) {
      CrashLog.write(`Kyora crash test in start-up step '${name}'\n`);
      process.exit(70);
    }
  },
  isDisabled(name: string) { ensureBegun(); return disabled.has(name); },
  /** Start-up has run cleanly for a while. */
  finished() { ensureBegun(); current = 'done'; append('done'); Log.app.info('Startup guard: start-up finished'); },
  /** A deliberate end (quit from the tray, Windows shutting down, the smoke test): the PC can tell
   *  this apart from a crash (the iPad could not), so it is no strike against the current step. */
  endedCleanly() {
    if (!begun || current === 'done') return;
    current = 'done';
    append('done');
  },
  /** The input check's "switch it back on". */
  enable(name: string) {
    disabled.delete(name);
    Defaults.set(disabledKey, [...disabled].sort());
    const strikes = Defaults.get<Record<string, number>>(strikesKey) ?? {};
    delete strikes[name];
    Defaults.set(strikesKey, strikes);
  },
};
