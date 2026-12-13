// Background work (BackgroundTasks.swift): the brain rests and consolidates only on mains power, with
// the PC idle, not more often than every six hours, and never while Kyora is busy.
import { describe, expect, it } from 'vitest';
import { mayConsolidate } from '../src/main/support/BackgroundTasks';

describe('background consolidation', () => {
  const resting = { onBattery: false, idleSeconds: 3600, sinceLast: 24 * 3600_000, busy: false };
  it('runs while the PC rests on mains power', () => {
    expect(mayConsolidate(resting)).toBe(true);
  });
  it('waits on battery, while the PC is used, after a recent run, or while Kyora works', () => {
    expect(mayConsolidate({ ...resting, onBattery: true })).toBe(false);
    expect(mayConsolidate({ ...resting, idleSeconds: 120 })).toBe(false);
    expect(mayConsolidate({ ...resting, sinceLast: 3600_000 })).toBe(false);
    expect(mayConsolidate({ ...resting, busy: true })).toBe(false);
  });
});
