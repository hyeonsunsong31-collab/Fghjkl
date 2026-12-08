// Windows' own voices chosen by the original's rules (SpeechOutputService.chooseVoice).
import { describe, expect, it } from 'vitest';
import { chooseVoice, sapiRate, type InstalledVoice } from '../src/main/voice/SystemVoice';

const v = (name: string, culture: string, gender: string): InstalledVoice => ({ name, culture, gender, age: 'adult' });
// What the GitHub Windows images have, then a Korean Windows 11 with English (UK) speech added.
const runner = [v('Microsoft David Desktop', 'en-US', 'male'), v('Microsoft Zira Desktop', 'en-US', 'female')];
const korean = [v('Microsoft David Desktop', 'en-US', 'male'), v('Microsoft George Desktop', 'en-GB', 'male'),
  v('Microsoft Hazel Desktop', 'en-GB', 'female'), v('Microsoft Heami Desktop', 'ko-KR', 'female'), v('Microsoft Zira Desktop', 'en-US', 'female')];

describe('system voice choice', () => {
  it('prefers a British woman, then any English woman when Windows has no British voice', () => {
    expect(chooseVoice(korean, 'en')?.name).toBe('Microsoft Hazel Desktop');
    expect(chooseVoice(runner, 'en')?.name).toBe('Microsoft Zira Desktop');
  });
  it('speaks Korean with Heami, and reports none when Windows has no Korean voice', () => {
    expect(chooseVoice(korean, 'ko')?.name).toBe('Microsoft Heami Desktop');
    expect(chooseVoice(runner, 'ko')).toBeNull();
  });
  it('keeps the first of equally good voices (Swift max(by:))', () => {
    expect(chooseVoice([v('A', 'en-GB', 'female'), v('B', 'en-GB', 'female')], 'en')?.name).toBe('A');
  });
});

describe('speed multiplier → SAPI steps', () => {
  it('maps 3× to +10, a third to −10 and Kyora\'s range to about ±3', () => {
    expect(sapiRate(1)).toBe(0);
    expect(sapiRate(3)).toBe(10);
    expect(sapiRate(1 / 3)).toBe(-10);
    expect(sapiRate(0.96)).toBe(0);
    expect(sapiRate(1.35)).toBe(3);
    expect(sapiRate(0.7)).toBe(-3);
    expect(sapiRate(100)).toBe(10);
  });
});
