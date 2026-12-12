// The settings panel reads the coding benchmark the way CodingStats stored it (an array of runs with
// ISO-8601 dates), so a measurement made on the iPad shows on the PC too.
import { describe, expect, it } from 'vitest';
import { lastCodingRun } from '../src/main/support/settingsIPC';

describe('coding stats file', () => {
  it('summarises the latest run by tier', () => {
    const run = (date: string, results: [string, 'easy' | 'medium' | 'hard', boolean, boolean][]) => ({
      version: 1, engine: 'Local Qwen3.5-9B (this PC)', date,
      results: results.map(([id, tier, passed, firstTry]) => ({ id, tier, passed, firstTry, testsPassed: passed ? 6 : 3, testsTotal: 6, answers: 1, seconds: 2, note: '' })),
    });
    const json = JSON.stringify([
      run('2026-12-01T10:00:00Z', [['a', 'easy', false, false]]),
      run('2026-12-12T09:30:00Z', [['a', 'easy', true, true], ['b', 'easy', true, false], ['c', 'medium', false, false], ['d', 'hard', true, true]]),
    ]);
    expect(lastCodingRun(json)).toEqual({
      date: Date.parse('2026-12-12T09:30:00Z') / 1000, engine: 'Local Qwen3.5-9B (this PC)', total: 4, passed: 3, firstTry: 2,
      tiers: [{ tier: 'easy', passed: 2, total: 2 }, { tier: 'medium', passed: 0, total: 1 }, { tier: 'hard', passed: 1, total: 1 }],
    });
  });

  it('shows nothing for a missing or damaged file', () => {
    expect(lastCodingRun('')).toBeNull();
    expect(lastCodingRun('[]')).toBeNull();
    expect(lastCodingRun('{"not":"a list"}')).toBeNull();
    expect(lastCodingRun('[{"date":"not a date","results":[]}]')).toBeNull();
  });
});
