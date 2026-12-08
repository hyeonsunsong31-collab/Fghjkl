// Opens URLs that leave Kyora: other apps, settings pages, phone calls, messages, the Store
// (Tools/URLOpener.swift). On Windows one route exists — the shell's protocol handlers — and the
// URL it refuses is kept for the click-to-open button, as on the iPad.
import { shell } from 'electron';
import { CrashLog } from '../support/CrashLog';
import { Log } from '../support/log';

class URLOpenerImpl {
  /** The last URL the system refused; offered to the user as a click-to-open button. */
  lastRefused = '';

  async open(url: string): Promise<boolean> {
    let scheme = '?';
    try { scheme = new URL(url).protocol.replace(':', ''); } catch { /* keep "?" */ }
    CrashLog.breadcrumb(`open url: ${scheme}`);
    this.lastRefused = '';
    try {
      await shell.openExternal(url, { activate: true });
      Log.tools.info(`Open ${scheme}: via shell -> opened`);
      return true;
    } catch (e: any) {
      this.lastRefused = url;
      Log.tools.info(`Open ${scheme}: via shell -> refused (${e?.message ?? e})`);
      return false;
    }
  }
}

export const URLOpener = new URLOpenerImpl();
