// The desktop attach check: the HUD's magenta marker is found in a screen capture, a wallpaper is not
// mistaken for it (Windows 11's blue "Bloom", white and cyan highlights).
import { describe, expect, it } from 'vitest';
import { markerPixels } from '../src/main/windows/screenCheck';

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
  const w = 960, h = 540;
  it('finds the marker in the middle of the screen', () => {
    // 120 CSS px at 1920 wide, captured at 960: a 60 px square.
    const shot = capture(w, h, (x, y) => (Math.abs(x - w / 2) < 30 && Math.abs(y - h / 2) < 30 ? [255, 0, 255] : [2, 6, 17]));
    expect(markerPixels(shot, w, h)).toBeGreaterThanOrEqual(3000);
  });
  it('sees nothing on wallpapers', () => {
    const bloom = capture(w, h, (x, y) => [Math.round((x / w) * 160), 120 + Math.round((y / h) * 110), 255]);
    const white = capture(w, h, () => [255, 255, 255]);
    expect(markerPixels(bloom, w, h)).toBe(0);
    expect(markerPixels(white, w, h)).toBe(0);
  });
});
