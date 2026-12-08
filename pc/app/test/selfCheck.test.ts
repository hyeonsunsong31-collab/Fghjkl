// The self-check's report and spoken summary (Support/SelfCheck.swift report(_:korean:)).
import { describe, expect, it } from 'vitest';
import { SelfCheck, type Item } from '../src/main/support/SelfCheck';

const items: Item[] = [
  { level: 'ok', text: 'Build: 1' },
  { level: 'warning', text: 'Battery saver is on' },
  { level: 'fixed', text: 'Listening restarted' },
  { level: 'problem', text: 'Microphone permission is off' },
  { level: 'ok', text: 'Storage: fine' },
];

describe('self-check report', () => {
  it('lists problems first with the original marks', () => {
    const r = SelfCheck.report(items, false);
    expect(r.text.split('\n')).toEqual([
      'Self-check:', '✗ Microphone permission is off', '! Battery saver is on', '🔧 Listening restarted', '✓ Build: 1', '✓ Storage: fine',
    ]);
  });

  it('speaks the original summaries', () => {
    expect(SelfCheck.report(items, false).spoken).toBe('Self-check complete, sir. I fixed 1, 1 needs your attention, 1 note. The details are on screen.');
    expect(SelfCheck.report(items, true).spoken).toBe('자가 진단을 마쳤습니다. 1개를 고쳤습니다, 직접 고치셔야 할 문제가 1개 있습니다, 참고할 사항이 1개 있습니다. 자세한 내용은 화면에 있습니다.');
    expect(SelfCheck.report([items[0]], false).spoken).toBe('All systems are working, sir.');
    expect(SelfCheck.report([items[0], items[2], items[2]], false).spoken).toBe('I fixed 2 problems, sir. Everything is working now.');
    expect(SelfCheck.report([items[0], items[2]], true).spoken).toBe('문제 1개를 고쳤고, 이제 모든 시스템이 정상입니다.');
    expect(SelfCheck.report([items[0]], true).text.split('\n')[0]).toBe('자가 진단 결과:');
  });
});
