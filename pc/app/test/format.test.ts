// Foundation's formatters as the chat, the attachment chips and the self-check show them.
import { describe, expect, it } from 'vitest';
import { byteCount, clock } from '../src/main/support/format';

describe('byteCount (ByteCountFormatter, .file)', () => {
  it.each([
    [0, 'Zero KB'], [1, '1 byte'], [999, '999 bytes'], [1000, '1 KB'], [512_000, '512 KB'], [1_499, '1 KB'],
    [980_400_000, '980.4 MB'], [1_000_000, '1 MB'], [12_345_678_901, '12.35 GB'], [2_000_000_000, '2 GB'],
  ])('%d bytes → %s', (bytes, text) => { expect(byteCount(bytes)).toBe(text); });

  it('writes Korean without a space', () => { expect(byteCount(12_345_678_901, true)).toBe('12.35GB'); });
});

describe('clock', () => {
  it.each([[0, '0:00'], [59.4, '0:59'], [61, '1:01'], [3600, '60:00']])('%d s → %s', (s, text) => { expect(clock(s)).toBe(text); });
});
