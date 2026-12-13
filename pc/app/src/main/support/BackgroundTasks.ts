// Background work (App/BackgroundTasks.swift): the brain is saved every half hour, and while the PC is
// on mains power and nobody has used it for a while, the hippocampus replays recent memories
// (consolidation) and learned synapses fade a little — what iOS ran as a processing task while the
// iPad charged. The records are checkpointed at the same moments.
import { powerMonitor } from 'electron';
import type { JarvisController } from '../agent/JarvisController';
import { Log } from './log';

/** Whether the resting brain may be consolidated now: mains power, the PC idle, not done lately, Kyora not busy. */
export function mayConsolidate(o: { onBattery: boolean; idleSeconds: number; sinceLast: number; busy: boolean }): boolean {
  if (o.onBattery) return false;
  if (o.idleSeconds < 10 * 60) return false;
  if (o.sinceLast < 6 * 3600_000) return false;
  return !o.busy;
}

export function startBackgroundTasks(c: JarvisController): () => void {
  let last = 0;
  let running = false;
  const refresh = setInterval(() => {
    void c.saveBrain();
    c.records.checkpointWAL();
  }, 30 * 60_000);
  const processing = setInterval(() => {
    if (running || !c.brain) return;
    const busy = c.busy || c.speech.isSpeaking || c.video.isWorking;
    if (!mayConsolidate({ onBattery: powerMonitor.isOnBatteryPower(), idleSeconds: powerMonitor.getSystemIdleTime(), sinceLast: Date.now() - last, busy })) return;
    running = true;
    last = Date.now();
    void (async () => {
      try {
        const replayed = await c.core.consolidate(c.brain, 32);
        await c.core.decay(c.brain, 0.999);
        await c.saveBrain();
        c.records.checkpointWAL();
        Log.memory.info(`Background: replayed ${replayed} memories and let the synapses rest (mains power, idle)`);
      } catch (e) {
        Log.memory.warn(`Background consolidation failed: ${(e as Error).message}`);
      } finally {
        running = false;
      }
    })();
  }, 5 * 60_000);
  return () => { clearInterval(refresh); clearInterval(processing); };
}
