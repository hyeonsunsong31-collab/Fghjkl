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

describe('brain panel', async () => {
  const { short, projector, yaw, pitch, systemColor } = await import('../src/renderer/panels/BrainPanel');
  it('writes counts as the original did', () => {
    expect(short(161_100_000_000)).toBe('161.1B');
    expect(short(536_900_000)).toBe('536.9M');
  });
  it('projects with the original camera', () => {
    const p = projector(0, 0, 400, 400)(0, 0, 0);
    expect(p.x).toBe(200);
    expect(p.y).toBe(200);
    expect(p.depth).toBeCloseTo(1 / 2.6, 6);
    // A point up the y axis lands above the centre; turning by π/2 brings +z to the right.
    expect(projector(0, 0, 400, 400)(0, 0.5, 0).y).toBeLessThan(200);
    expect(projector(Math.PI / 2, 0, 400, 400)(0, 0, 0.5).x).toBeGreaterThan(200);
    expect(yaw(1, 100, 0)).toBeCloseTo(2, 6);
    expect(pitch(0)).toBe(-0.25);
    expect(systemColor('thalamus')).toEqual({ r: 1, g: 0.72, b: 0.25, a: 1 });
  });
});
