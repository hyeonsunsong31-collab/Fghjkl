// The screen check used when attaching to the desktop (pure, so it can be tested anywhere).

/** Magenta pixels (the HUD's check marker) around the middle of a BGRA screen capture. */
export function markerPixels(bgra: Buffer, width: number, height: number): number {
  const half = Math.round(Math.min(width, height) * 0.12);
  const cx = Math.round(width / 2), cy = Math.round(height / 2);
  let hits = 0;
  for (let y = Math.max(0, cy - half); y < Math.min(height, cy + half); y++) {
    for (let x = Math.max(0, cx - half); x < Math.min(width, cx + half); x++) {
      const i = (y * width + x) * 4;
      const b = bgra[i], g = bgra[i + 1], r = bgra[i + 2];
      if (r > 200 && b > 200 && g < 70) hits++;
    }
  }
  return hits;
}
