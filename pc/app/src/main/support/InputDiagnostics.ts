// A live record of the input side — text field, microphone, recogniser — readable on the PC itself:
// the input check (click the status line under the chat) or Documents › Kyora › Logs › input.txt.
// Events only: never the user's words (Support/InputDiagnostics.swift).
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { EventEmitter } from 'node:events';
import { JarvisPaths } from '../paths';
import { BUILD } from '../../shared/types';
import { Log } from './log';

export interface InputEvent { id: number; time: number; text: string }

export const BuildInfo = { version: BUILD, get label() { return 'BUILD ' + BUILD; } };

class InputDiagnosticsImpl extends EventEmitter {
  events: InputEvent[] = [];
  fieldSize = '—';
  keyboard = 'hidden';
  lastWords: number | null = null;
  lastError = '';
  private pending: string[] = [];
  private flushTimer?: NodeJS.Timeout;
  private nextID = 1;
  private started = false;

  private get fileURL() { return path.join(JarvisPaths.logs, 'input.txt'); }

  start() {
    if (this.started) return;
    this.started = true;
    try {
      if (fs.statSync(this.fileURL).size > 400_000) {
        const old = path.join(JarvisPaths.logs, 'input-previous.txt');
        fs.rmSync(old, { force: true });
        fs.renameSync(this.fileURL, old);
      }
    } catch { /* no file yet */ }
    this.note(`Launch · ${BuildInfo.label} · Windows ${os.release()} · ${os.cpus()[0]?.model?.trim() ?? 'PC'}`);
  }

  stamp(t: number) {
    const d = new Date(t);
    const p = (n: number, w = 2) => String(n).padStart(w, '0');
    return `${p(d.getHours())}:${p(d.getMinutes())}:${p(d.getSeconds())}.${p(d.getMilliseconds(), 3)}`;
  }

  /** Record one input event (shown in the input check, written to Logs/input.txt). */
  note(text: string) {
    Log.agent.info(`Input event: ${text}`);
    const now = Date.now();
    this.events.push({ id: this.nextID++, time: now, text });
    if (this.events.length > 120) this.events.splice(0, this.events.length - 120);
    this.pending.push(`[${this.stamp(now)}] ${text}`);
    this.emit('changed');
    if (!this.flushTimer) this.flushTimer = setTimeout(() => this.flush(), 500);
  }

  fieldLaidOut(width: number, height: number) {
    const text = `${Math.round(width)}×${Math.round(height)} px`;
    this.fieldSize = width < 60 ? text + ' (too narrow)' : text;
    this.note('Text field laid out: ' + this.fieldSize);
  }

  /** Everything in the input check as plain text (to copy), with the recogniser's and microphone's state. */
  report(recogniser: string, microphone: string): string {
    const words = this.lastWords ? this.stamp(this.lastWords) : 'none yet';
    const lines = [BuildInfo.label, 'Text field: ' + this.fieldSize, 'Keyboard: ' + this.keyboard, 'Recogniser: ' + recogniser,
      'Microphone: ' + microphone, 'Last words: ' + words, 'Last error: ' + (this.lastError || 'none'), ''];
    lines.push(...this.events.slice(-40).map((e) => `[${this.stamp(e.time)}] ${e.text}`));
    return lines.join('\n');
  }

  flush() {
    this.flushTimer = undefined;
    const lines = this.pending;
    this.pending = [];
    if (!lines.length) return;
    fs.appendFile(this.fileURL, lines.join('\n') + '\n', () => {});
  }
}

export const InputDiagnostics = new InputDiagnosticsImpl();
