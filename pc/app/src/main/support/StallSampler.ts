// Evidence for freezes (Support/StallSampler.swift and the controller's stall monitor). When the
// main process (IPC from the HUD, speech callbacks, every service) stops responding for more than a
// moment, a watchdog thread pauses it through the inspector, reads its JavaScript call stack and
// writes it to the log and to Documents › Kyora › Logs › stalls.txt — so a freeze that happens on
// one PC shows exactly which code held the main thread. The iPad used a signal and backtrace();
// Node's equivalent is an inspector session a worker thread opens to the main thread.
//
// Off while a debugger is attached (Kyora started with --inspect).
import { Worker } from 'node:worker_threads';
import inspector from 'node:inspector';
import path from 'node:path';
import { JarvisPaths } from '../paths';
import { CrashLog } from './CrashLog';
import { Log } from './log';

/** The watchdog: runs on its own thread, so it keeps time while the main thread is stuck. */
const WATCHDOG = String.raw`
const { workerData, parentPort } = require('node:worker_threads');
const inspector = require('node:inspector');
const fs = require('node:fs');
const beat = new BigInt64Array(workerData.beat);
const crumbLength = new Int32Array(workerData.crumb, 0, 1);
const crumbBytes = new Uint8Array(workerData.crumb, 4);
let lastSample = 0;
let sampling = false;

function crumb() {
  const n = Math.max(0, Math.min(crumbBytes.length, Atomics.load(crumbLength, 0)));
  return Buffer.from(crumbBytes.slice(0, n)).toString('utf8');
}

function frameText(f) {
  const file = (f.url || '').split(/[\\/]/).pop() || '?';
  return (f.functionName || '(anonymous)') + ' ' + file + ':' + (f.location.lineNumber + 1) + ':' + (f.location.columnNumber + 1);
}

// Pause the main thread, read its stack, resume it. A pause that only lands after the thread is
// free again is resumed at once and not recorded (its stack would point at innocent code).
function sample(stuckFor) {
  let session;
  try { session = new inspector.Session(); session.connectToMainThread(); } catch (e) { return record(stuckFor, []); }
  let recorded = false;
  const close = () => { try { session.post('Debugger.disable', () => { try { session.disconnect(); } catch (e) {} }); } catch (e) { try { session.disconnect(); } catch (e2) {} } };
  session.on('Debugger.paused', (m) => {
    const frames = (m.params.callFrames || []).slice(0, 28).map(frameText);
    try { session.post('Debugger.resume', () => close()); } catch (e) { /* disconnected: that resumed it */ }
    if (!recorded) { recorded = true; record(stuckFor, frames); }
  });
  session.post('Debugger.enable', () => session.post('Debugger.pause'));
  setTimeout(() => { if (!recorded) { recorded = true; record(stuckFor, []); close(); } }, 700);
}

function record(stuckFor, frames) {
  sampling = false;
  const secs = stuckFor.toFixed(1);
  const report = 'Main thread stuck ' + secs + 's (last step: ' + crumb() + ')' + (frames.length ? '\n' + frames.join('\n') : '\n(no JavaScript on the stack: native code)');
  try { fs.appendFileSync(workerData.logFile, '[' + new Date().toISOString() + '] ' + report + '\n\n'); } catch (e) {}
  // A long one straight to the error output too: the main thread, which writes the log, may stay stuck.
  if (stuckFor >= 5) { try { fs.writeSync(2, new Date().toISOString() + ' [app] ' + report.replace(/\n/g, '\n    ') + '\n'); } catch (e) {} }
  parentPort.postMessage({ report, seconds: stuckFor, frames });
}

setInterval(() => {
  if (sampling) return;
  const now = Date.now();
  const stuck = (now - Number(Atomics.load(beat, 0))) / 1000;
  if (stuck > 1.2 && (now - lastSample) / 1000 > 6) {
    lastSample = now;
    sampling = true;
    sample(stuck);
  }
}, 250);
`;

class StallSamplerImpl {
  private worker?: Worker;
  private beat?: BigInt64Array;
  private crumbLength?: Int32Array;
  private crumbBytes?: Uint8Array;
  private heartbeat?: NodeJS.Timeout;
  private monitor?: NodeJS.Timeout;
  private lastTick = 0;
  private reports: string[] = [];
  private readonly encoder = new TextEncoder();
  /** The longest the main thread was late this session, in seconds (the controller's worstStall). */
  worstStall = 0;

  /** The latest stall reports (newest first), for the self-check and diagnostics. */
  get recentReports(): string[] { return [...this.reports]; }
  get logFile(): string { return path.join(JarvisPaths.logs, 'stalls.txt'); }

  /** Call once at launch, on the main thread. */
  start() {
    if (this.monitor) return;
    // The controller's stall monitor: a 250 ms timer that notices when it runs late.
    this.lastTick = performance.now();
    this.monitor = setInterval(() => this.tick(), 250);
    this.monitor.unref();
    if (inspector.url()) { Log.agent.info('Stall sampler: off (debugger attached)'); return; }
    try {
      const beatBuffer = new SharedArrayBuffer(8);
      const crumbBuffer = new SharedArrayBuffer(4 + 640);
      this.beat = new BigInt64Array(beatBuffer);
      this.crumbLength = new Int32Array(crumbBuffer, 0, 1);
      this.crumbBytes = new Uint8Array(crumbBuffer, 4);
      Atomics.store(this.beat, 0, BigInt(Date.now()));
      this.heartbeat = setInterval(() => { if (this.beat) Atomics.store(this.beat, 0, BigInt(Date.now())); }, 100);
      this.heartbeat.unref();
      CrashLog.mirror = (text) => this.shareBreadcrumb(text);
      this.shareBreadcrumb(CrashLog.lastBreadcrumb);
      const worker = new Worker(WATCHDOG, { eval: true, workerData: { beat: beatBuffer, crumb: crumbBuffer, logFile: this.logFile } });
      worker.unref();
      worker.on('message', (m: { report: string; seconds: number; frames: string[] }) => this.received(m));
      worker.on('error', (e) => Log.agent.error(`Stall sampler stopped: ${e?.message ?? e}`));
      this.worker = worker;
      Log.agent.info('Stall sampler: watching the main thread');
    } catch (e: any) {
      Log.agent.error(`Stall sampler unavailable: ${e?.message ?? e}`);
    }
  }

  stop() {
    if (this.heartbeat) clearInterval(this.heartbeat);
    if (this.monitor) clearInterval(this.monitor);
    this.heartbeat = this.monitor = undefined;
    void this.worker?.terminate();
    this.worker = undefined;
    CrashLog.mirror = null;
  }

  /** Count stalls from now on (the original reset the worst stall when interaction began). */
  resetWorst() { this.worstStall = 0; }

  /** A window's renderer stopped responding (Chromium's hang monitor), or came back. */
  noteRendererHang(window: string, seconds: number | null) {
    const step = CrashLog.lastBreadcrumb;
    const report = seconds == null ? `${window} renderer unresponsive (last step: ${step})` : `${window} renderer was unresponsive for ${seconds.toFixed(1)}s (last step: ${step})`;
    this.insert(report);
    Log.agent.error(`Stall: ${report}`);
    this.append(report);
  }

  private tick() {
    const now = performance.now();
    const late = (now - this.lastTick) / 1000 - 0.25;
    this.lastTick = now;
    if (late > this.worstStall) this.worstStall = late;
    if (late > 0.6) {
      const secs = late.toFixed(2);
      Log.agent.error(`Main thread stalled for ${secs}s (last main-thread step: ${CrashLog.lastMainStep}; last step anywhere: ${CrashLog.lastBreadcrumb})`);
      CrashLog.breadcrumb(`main thread stalled ${secs}s`, false);
    }
  }

  private shareBreadcrumb(text: string) {
    if (!this.crumbBytes || !this.crumbLength) return;
    const { written } = this.encoder.encodeInto(text, this.crumbBytes);
    Atomics.store(this.crumbLength, 0, written ?? 0);
  }

  private received(m: { report: string; seconds: number; frames: string[] }) {
    this.insert(m.report);
    Log.agent.error(`Stall sample: main thread stuck ${m.seconds.toFixed(1)}s`);
    m.frames.forEach((f, i) => Log.agent.error(`Stall frame ${i}: ${f}`));
  }

  private insert(report: string) {
    this.reports.unshift(report);
    if (this.reports.length > 5) this.reports.length = 5;
  }

  private append(report: string) {
    void import('node:fs').then((fs) => fs.appendFile(this.logFile, `[${new Date().toISOString()}] ${report}\n\n`, () => {}));
  }
}

export const StallSampler = new StallSamplerImpl();
