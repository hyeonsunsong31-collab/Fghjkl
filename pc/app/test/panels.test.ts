// The panels' small rules: help lines run their quoted command; "show in folder" only ever opens
// Kyora's own files.
import path from 'node:path';
import { describe, expect, it } from 'vitest';
import { ownFile } from '../src/main/memory/recordsIPC';
import { lineCommand } from '../src/renderer/panels/HelpPanel';

describe('help lines', () => {
  it('run the first quoted command, as the iPad did', () => {
    expect(lineCommand('"Wake up Kyora" / "쿄라 일어나"')).toBe('Wake up Kyora');
    expect(lineCommand('"아이유 노래 틀어줘" · "일시정지" · "다음 곡"')).toBe('아이유 노래 틀어줘');
    expect(lineCommand('비상 웨이크 버튼(화면 오른쪽 아래)')).toBeNull();
    expect(lineCommand('만든 뒤 고치기: "바퀴를 금색으로 바꿔"')).toBeNull();
  });
});

describe('show in folder', () => {
  const documents = path.resolve('/home/me/Documents');
  const root = path.join(documents, 'Kyora');
  it('opens files in Kyora\'s folder, by the path the records keep or an absolute one', () => {
    expect(ownFile('Kyora/Exports/transcript-2026-12-12.md', documents, root)).toBe(path.join(root, 'Exports', 'transcript-2026-12-12.md'));
    expect(ownFile(path.join(root, 'Videos', 'cat.mp4'), documents, root)).toBe(path.join(root, 'Videos', 'cat.mp4'));
  });
  it('refuses anything outside it', () => {
    expect(ownFile('Kyora/../secret.txt', documents, root)).toBeNull();
    expect(ownFile('KyoraEvil/file.txt', documents, root)).toBeNull();
    expect(ownFile('/etc/passwd', documents, root)).toBeNull();
    expect(ownFile('Kyora', documents, root)).toBeNull();
    expect(ownFile('', documents, root)).toBeNull();
    expect(ownFile('Kyora/a\0b', documents, root)).toBeNull();
  });
});
