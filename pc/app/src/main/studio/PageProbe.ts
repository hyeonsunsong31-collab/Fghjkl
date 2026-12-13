// Checking a web product (StudioHost's PageProbe): the page opens off screen in its own sandbox, its
// runtime errors are collected, and its built-in self-test runs (games and apps Kyora makes expose
// `window.__game` / `window.__app` with `selfTest()`). A page that does not answer in 10 s gets one more
// try with 20 s (a cold renderer on a busy PC can be slow), as on the iPad.
import { BrowserWindow, session } from 'electron';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import { Log } from '../support/log';

/** The studio's own browsing sessions: products never share storage or permissions with Kyora's pages,
 *  and the automatic checks never leave scores or settings in the product the user plays. */
export function studioSession(use: 'preview' | 'probe' = 'preview'): Electron.Session {
  const s = session.fromPartition(use === 'probe' ? 'kyora-studio-probe' : 'kyora-studio');
  s.setPermissionRequestHandler((_wc, _permission, callback) => callback(false));
  return s;
}

const SELF_TEST = `(function () {
  try {
    var t = window.__game || window.__app;
    if (!t || !t.selfTest) return JSON.stringify({ none: true });
    var r = t.selfTest();
    return JSON.stringify(r);
  } catch (e) { return JSON.stringify({ ok: false, details: ['✗ selfTest threw: ' + e.message] }); }
})()`;

export async function checkPage(file: string): Promise<string[]> {
  const errors: string[] = [];
  const make = () => {
    const w = new BrowserWindow({
      show: false, width: 900, height: 900,
      webPreferences: { sandbox: true, contextIsolation: true, nodeIntegration: false, session: studioSession('probe'), backgroundThrottling: false, spellcheck: false },
    });
    w.webContents.setAudioMuted(true);
    w.webContents.setWindowOpenHandler(() => ({ action: 'deny' }));
    w.webContents.on('will-navigate', (e, url) => { if (!url.startsWith(pathToFileURL(path.dirname(file)).href)) e.preventDefault(); });
    w.webContents.on('console-message', (event) => {
      const e = event as unknown as { level?: string | number; message?: string };
      const level = e.level;
      if (level !== 'error' && level !== 3) return;
      const m = String(e.message ?? '');
      if (/^Uncaught \(in promise\)/.test(m)) errors.push('promise: ' + m.replace(/^Uncaught \(in promise\)\s*/, ''));
      else if (/^Uncaught /.test(m)) errors.push('error: ' + m.replace(/^Uncaught\s*/, ''));
    });
    w.webContents.on('did-fail-load', (_e, code, description, _url, mainFrame) => { if (mainFrame && code !== -3) errors.push(`load: ${description}`); });
    return w;
  };
  const load = (w: BrowserWindow, seconds: number) => Promise.race([
    w.loadFile(file).then(() => true, () => false),
    new Promise<boolean>((resolve) => setTimeout(() => resolve(false), seconds * 1000)),
  ]);
  let w = make();
  const checks: string[] = [];
  try {
    let ok = await load(w, 10);
    if (!ok && !errors.length) {
      Log.studio.info('Studio: page did not answer in 10 s; trying once more');
      w.destroy();
      w = make();
      ok = await load(w, 20);
    }
    if (!ok) checks.push('✗ the page did not load');
    await new Promise((r) => setTimeout(r, 500));
    if (ok) {
      try {
        const raw = String(await w.webContents.executeJavaScript(SELF_TEST, true));
        const json = JSON.parse(raw) as { none?: boolean; ok?: boolean; details?: string[] };
        if (json.none) checks.push('• no built-in self-test on this page');
        else {
          for (const line of json.details ?? []) checks.push(String(line));
          if (json.ok === true && !checks.length) checks.push('✓ self-test passed');
        }
      } catch { /* the page's script did not run */ }
    }
    for (const e of errors.slice(0, 5)) checks.push('✗ ' + e);
    if (ok && !errors.length) checks.push('✓ no runtime errors');
  } finally {
    if (!w.isDestroyed()) w.destroy();
  }
  Log.studio.info(`Studio: verified ${path.basename(file)} — ${checks.filter((c) => c.startsWith('✗')).length} problem(s)`);
  return checks;
}
