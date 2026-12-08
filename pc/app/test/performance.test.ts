// How hard Kyora may work on the laptop (support/PerformanceProfile.ts): the original budgets with no
// model or a 4K window and on battery; raised budgets with the loaded model's window on mains power.
import { beforeEach, describe, expect, it } from 'vitest';
import { PerformanceProfile, ORIGINAL_LATTICE, MAINS_LATTICE } from '../src/main/support/PerformanceProfile';
import { LlamaServer } from '../src/main/llm/LlamaServer';
import { DeviceState } from '../src/main/support/DeviceState';
import type { LanguageEngine } from '../src/main/llm/types';

function power(onAC: boolean, batterySaver = false) {
  (DeviceState as any).power = { batteryPercent: 80, onAC, batterySaver };
}

function setup(contextSize: number | null, tps = 0, pps = 0) {
  const server = new LlamaServer();
  if (contextSize !== null) (server as any).config = { contextSize };
  server.tokensPerSecond = tps;
  server.promptTokensPerSecond = pps;
  return { server, profile: new PerformanceProfile(server) };
}

const engine = {} as LanguageEngine;
const deep = {} as LanguageEngine;
const body = { batteryLevel: 1, isCharging: true, thermalState: 0, lowPowerMode: false };

describe('performance profile', () => {
  beforeEach(() => power(true));

  it('keeps the original budgets with no model loaded', () => {
    const { profile } = setup(null);
    expect([profile.tokenBudget(false), profile.tokenBudget(true)]).toEqual([900, 1600]);
    expect([profile.attachmentChars(true), profile.attachmentChars(false)]).toEqual([2400, 600]);
    expect([profile.codeExcerptChars, profile.codePlanTokens, profile.benchAnswerTokens, profile.designTokens]).toEqual([4000, 1600, 1200, 2400]);
  });

  it('raises the budgets with the context window', () => {
    const k16 = setup(16_384).profile;
    expect([k16.tokenBudget(false), k16.tokenBudget(true), k16.attachmentChars(true), k16.attachmentChars(false)]).toEqual([4000, 6400, 9600, 2400]);
    expect([k16.codeExcerptChars, k16.codePlanTokens, k16.benchAnswerTokens]).toEqual([24_000, 4096, 2048]);
    const k32 = setup(32_768).profile;
    expect([k32.tokenBudget(false), k32.tokenBudget(true), k32.attachmentChars(true)]).toEqual([8000, 12_800, 19_200]);
    expect(setup(4096).profile.tokenBudget(false)).toBe(900);
  });

  it('stretches deadlines to the measured speed, never below the original', () => {
    const { profile } = setup(16_384, 40, 800);
    expect(profile.deadline(engine, 25, 900, false)).toBe(25); // not a local engine
    profile.useServer(engine);
    expect(profile.deadline(engine, 25, 900, false)).toBeCloseTo((1060 / 40 + 4700 / 800) * 1.3 + 3, 9);
    expect(profile.deadline(engine, 45, 900, true)).toBeCloseTo((1420 / 40 + 5700 / 800) * 1.3 + 3 + 20, 9);
    const fast = setup(16_384, 4000, 80_000).profile;
    fast.useServer(engine);
    expect(fast.deadline(engine, 25, 100, false)).toBe(25);
  });

  it('allows a first request 90 s before anything is measured', () => {
    const { profile } = setup(16_384);
    profile.useServer(engine);
    expect(profile.deadline(engine, 25, 900, false)).toBe(90);
  });

  it('gives Deep Think its thinking budget: 2,048 tokens on mains, 512 on battery', () => {
    const { profile } = setup(16_384, 40, 800);
    profile.useServer(deep, true);
    expect(profile.thinkingBudget()).toBe(2048);
    expect(profile.deadline(deep, 25, 900, false)).toBeCloseTo(((1060 + 2048) / 40 + 4700 / 800) * 1.3 + 3, 9);
    power(false);
    expect(profile.thinkingBudget()).toBe(512);
    power(true, true);
    expect(profile.thinkingBudget()).toBe(512);
  });

  it('runs the lattice faster on mains power only', () => {
    const { profile } = setup(16_384);
    expect(profile.latticeMode(true, false, body)).toEqual({ ...MAINS_LATTICE, panelVisible: true, paused: false, body });
    power(false);
    expect(profile.latticeMode(false, true, body)).toEqual({ ...ORIGINAL_LATTICE, panelVisible: false, paused: true, body });
    power(true, true);
    expect(profile.latticeMode(true, false, body).periodMs).toBe(250);
    power(true);
    profile.fullscreenApp = true;
    expect(profile.latticeMode(true, false, body).periodMs).toBe(250);
    profile.fullscreenApp = false;
    profile.heavyWork = () => true;
    expect(profile.latticeMode(true, false, body).idleCap).toBe(4000);
  });
});
