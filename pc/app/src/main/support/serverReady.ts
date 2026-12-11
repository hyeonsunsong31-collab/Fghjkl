// Waiting for a local AI server (llama-server, whisper-server) that may restart on the way: after a
// crash it starts again by itself, and after repeated failures the runtime moves it to another
// engine (CUDA → Vulkan → CPU). A caller waiting for it follows those restarts instead of giving up
// at the first one.
import type { EventEmitter } from 'node:events';

export interface Restartable extends EventEmitter {
  readonly ready: boolean;
  /** The current start attempt (replaced by each restart; each one emits 'launch'). */
  readonly starting: Promise<void> | undefined;
  /** A restart, or a switch to another engine, is on its way. */
  readonly retrying: boolean;
}

/** True once the server is ready; false when it stopped for good or `timeoutMs` ran out. */
export async function readyOrNot(s: Restartable, timeoutMs: number): Promise<boolean> {
  const deadline = Date.now() + timeoutMs;
  while (!s.ready) {
    const left = deadline - Date.now();
    const attempt = s.starting;
    if (left <= 0 || !attempt) return false;
    let timer: NodeJS.Timeout | undefined;
    const timedOut = await Promise.race([
      attempt.then(() => false, () => false),
      new Promise<boolean>((resolve) => { timer = setTimeout(() => resolve(true), left); }),
    ]);
    clearTimeout(timer);
    if (s.ready) return true;
    if (timedOut) return false;
    if (s.starting !== attempt) continue; // a new attempt began meanwhile
    if (!s.retrying) return false;        // stopped, and nothing will start it again
    // The next attempt begins shortly (a restart waits a moment; another engine is looked up first).
    await new Promise<void>((resolve) => {
      const done = () => { clearTimeout(t); s.off('launch', done); resolve(); };
      const t = setTimeout(done, Math.max(0, Math.min(5000, deadline - Date.now())));
      s.on('launch', done);
    });
  }
  return true;
}
