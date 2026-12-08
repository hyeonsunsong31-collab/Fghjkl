// The screen check used when attaching to the desktop (pure, so it can be tested anywhere).
//
// The HUD shows magenta squares for a moment at the spots where nothing covers the desktop; a capture
// of the screen must show them there (a black or hidden window shows none). A capture taken just
// before the squares appear is the baseline, so a magenta wallpaper is never taken for them.

/** Where the squares may go, as fractions of the screen (the HUD fills it). */
export const PROBE_SPOTS: readonly { x: number; y: number }[] = [
  { x: 0.5, y: 0.5 },
  { x: 0.25, y: 0.3 }, { x: 0.75, y: 0.3 }, { x: 0.25, y: 0.7 }, { x: 0.75, y: 0.7 },
  { x: 0.5, y: 0.2 }, { x: 0.5, y: 0.8 }, { x: 0.1, y: 0.5 }, { x: 0.9, y: 0.5 },
  { x: 0.1, y: 0.15 }, { x: 0.9, y: 0.15 }, { x: 0.1, y: 0.85 }, { x: 0.9, y: 0.85 },
];

/** A square's side in CSS pixels. */
export const PROBE_SIZE = 96;

function magenta(bgra: Buffer, i: number): boolean {
  const b = bgra[i], g = bgra[i + 1], r = bgra[i + 2];
  return r > 200 && b > 200 && g < 70;
}

/** Magenta pixels in a square of `half` pixels around each spot (capture pixels) of a BGRA capture. */
export function markerHits(bgra: Buffer, width: number, height: number, spots: readonly { x: number; y: number }[], half: number): number[] {
  return spots.map((s) => {
    let hits = 0;
    const cx = Math.round(s.x), cy = Math.round(s.y), h = Math.max(1, Math.round(half));
    for (let y = Math.max(0, cy - h); y < Math.min(height, cy + h); y++) {
      for (let x = Math.max(0, cx - h); x < Math.min(width, cx + h); x++) {
        if (magenta(bgra, (y * width + x) * 4)) hits++;
      }
    }
    return hits;
  });
}

/** The spots where a square showed: at least a third of it more magenta than before it appeared
 *  (a desktop icon or the cursor may cover part of one). */
export function markersSeen(before: number[], after: number[], half: number): boolean[] {
  const area = (2 * Math.max(1, Math.round(half))) ** 2;
  return after.map((n, i) => n - (before[i] ?? 0) >= Math.max(12, area / 3));
}
