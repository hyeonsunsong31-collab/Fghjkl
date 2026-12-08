// The desktop attach check: the HUD's magenta squares are found in a screen capture where nothing covers
// them, a wallpaper is not mistaken for them (Windows 11's blue "Bloom", white, even magenta).
import { describe, expect, it } from 'vitest';
import { markerHits, markersSeen, PROBE_SPOTS } from '../src/main/windows/screenCheck';

function capture(width: number, height: number, paint: (x: number, y: number) => [number, number, number]): Buffer {
  const buf = Buffer.alloc(width * height * 4);
  for (let y = 0; y < height; y++) for (let x = 0; x < width; x++) {
    const [r, g, b] = paint(x, y);
    const i = (y * width + x) * 4;
    buf[i] = b; buf[i + 1] = g; buf[i + 2] = r; buf[i + 3] = 255;
  }
  return buf;
}

describe('screen check', () => {
  // 1024×768 captured at 720×540 (the capture keeps the screen's shape); 96 px squares at zoom 1.
  const w = 720, h = 540, half = (96 / 2) * (720 / 1024);
  const spots = PROBE_SPOTS.map((s) => ({ x: s.x * w, y: s.y * h }));
  const hud = (): [number, number, number] => [2, 6, 17];
  const near = (x: number, y: number, s: { x: number; y: number }) => Math.abs(x - s.x) < half && Math.abs(y - s.y) < half;

  it('finds the squares where they were drawn', () => {
    const before = capture(w, h, hud);
    const after = capture(w, h, (x, y) => (spots.some((s) => near(x, y, s)) ? [255, 0, 255] : hud()));
    const seen = markersSeen(markerHits(before, w, h, spots, half), markerHits(after, w, h, spots, half), half);
    expect(seen.every(Boolean)).toBe(true);
  });

  it('sees nothing where a window covers the desktop, and nothing of a black HUD', () => {
    // A console window over the middle: only the squares outside it show.
    const covered = (x: number, y: number) => x > 40 && x < 700 && y > 40 && y < 470;
    const before = capture(w, h, (x, y) => (covered(x, y) ? [12, 12, 12] : hud()));
    const after = capture(w, h, (x, y) => (covered(x, y) ? [12, 12, 12] : spots.some((s) => near(x, y, s)) ? [255, 0, 255] : hud()));
    const seen = markersSeen(markerHits(before, w, h, spots, half), markerHits(after, w, h, spots, half), half);
    expect(seen[0]).toBe(false);
    expect(seen.some(Boolean)).toBe(true);
    const black = capture(w, h, () => [0, 0, 0]);
    const none = markersSeen(markerHits(black, w, h, spots, half), markerHits(black, w, h, spots, half), half);
    expect(none.some(Boolean)).toBe(false);
  });

  it('is not fooled by wallpapers, not even a magenta one', () => {
    const bloom = capture(w, h, (x, y) => [Math.round((x / w) * 160), 120 + Math.round((y / h) * 110), 255]);
    const white = capture(w, h, () => [255, 255, 255]);
    const pink = capture(w, h, () => [255, 0, 255]);
    for (const shot of [bloom, white]) expect(markerHits(shot, w, h, spots, half).every((n) => n === 0)).toBe(true);
    // The HUD hidden behind a magenta wallpaper: the squares change nothing.
    const hits = markerHits(pink, w, h, spots, half);
    expect(markersSeen(hits, hits, half).some(Boolean)).toBe(false);
  });

  it('accepts a square partly covered by an icon', () => {
    const s = spots[1];
    const before = capture(w, h, hud);
    const after = capture(w, h, (x, y) => (near(x, y, s) && x > s.x - half / 2 ? [255, 0, 255] : hud()));
    expect(markersSeen(markerHits(before, w, h, [s], half), markerHits(after, w, h, [s], half), half)).toEqual([true]);
  });
});
