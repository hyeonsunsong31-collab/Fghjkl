// kyora:// links (and the older jarvis:// links in shortcuts made before the rename), as on the iPad
// (JarvisApp.handle): kyora://wake · kyora://ask?text=… · kyora://open3d · kyora://sleep ·
// kyora://bridge?status=…. Windows starts Kyora with the link as an argument (the installer registers
// both schemes); a running Kyora gets it from the second launch.
import type { JarvisController } from '../agent/JarvisController';
import { Log } from '../support/log';

/** The link among a launch's arguments, if any. */
export function linkIn(argv: readonly string[]): string | undefined {
  return argv.find((a) => /^(kyora|jarvis):/i.test(a));
}

/** What a link asks for (the iPad's rules: an unknown host, or none, wakes Kyora). */
export type LinkAction =
  | { kind: 'wake' }
  | { kind: 'ask'; text: string }
  | { kind: 'open3d' }
  | { kind: 'sleep' }
  | { kind: 'bridge'; status: string };

export function parseLink(raw: string): LinkAction | null {
  let url: URL;
  try { url = new URL(raw); } catch { return null; }
  const scheme = url.protocol.replace(/:$/, '').toLowerCase();
  if (scheme !== 'kyora' && scheme !== 'jarvis') return null;
  const query = url.searchParams;
  switch (url.hostname) {
    case 'wake': return { kind: 'wake' };
    case 'ask': {
      // The link is text a person (or a shortcut) wrote: keep it to a message's length.
      const text = (query.get('text') ?? '').trim().slice(0, 4000);
      return text ? { kind: 'ask', text } : { kind: 'wake' };
    }
    case 'open3d': return { kind: 'open3d' };
    case 'sleep': return { kind: 'sleep' };
    case 'bridge': return { kind: 'bridge', status: query.get('status') ?? 'success' };
    default: return { kind: 'wake' };
  }
}

export function openLink(raw: string, c: JarvisController): boolean {
  const action = parseLink(raw);
  if (!action) return false;
  Log.app.info(`Link: ${action.kind}`);
  switch (action.kind) {
    case 'wake': c.wake('shortcut'); break;
    case 'ask': c.submit(action.text, 'shortcut'); break;
    case 'open3d': c.wake('shortcut', false); c.setSpaceOpen(true); break;
    case 'sleep': void c.sleep(); break;
    case 'bridge': c.statusNote = `Kyora Bridge: ${action.status}`; break;
  }
  return true;
}
