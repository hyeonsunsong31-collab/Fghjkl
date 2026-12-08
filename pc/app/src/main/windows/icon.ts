// Kyora's icon, drawn once at start-up (no image files to ship): the core's rings on deep navy —
// the outer six segments and the three thick inner arcs in cyan around a white-hot centre.
import { nativeImage, type NativeImage } from 'electron';

let cached: NativeImage | undefined;

function draw(size: number): Buffer {
  const px = Buffer.alloc(size * size * 4);
  const c = size / 2;
  const put = (x: number, y: number, r: number, g: number, b: number, a: number) => {
    const i = (y * size + x) * 4;
    // Over-composite onto what is there (straight alpha while drawing, BGRA).
    const da = px[i + 3] / 255;
    const oa = a + da * (1 - a);
    if (oa <= 0) return;
    const mix = (src: number, dst: number) => Math.round((src * a + dst * da * (1 - a)) / oa);
    px[i] = mix(b, px[i]); px[i + 1] = mix(g, px[i + 1]); px[i + 2] = mix(r, px[i + 2]); px[i + 3] = Math.round(oa * 255);
  };
  const ring = (radius: number, width: number, segments: number, gap: number, rot: number, alpha: number) => {
    for (let y = 0; y < size; y++) for (let x = 0; x < size; x++) {
      const dx = x + 0.5 - c, dy = y + 0.5 - c;
      const d = Math.hypot(dx, dy);
      const edge = Math.min(1, Math.max(0, width / 2 - Math.abs(d - radius) + 0.5));
      if (edge <= 0) continue;
      const seg = (2 * Math.PI) / segments;
      let a = Math.atan2(dy, dx) - rot;
      a = ((a % seg) + seg) % seg;
      if (a > seg * (1 - gap)) continue;
      put(x, y, 0, 230, 255, edge * alpha);
    }
  };
  // Background disc.
  for (let y = 0; y < size; y++) for (let x = 0; x < size; x++) {
    const d = Math.hypot(x + 0.5 - c, y + 0.5 - c);
    const edge = Math.min(1, Math.max(0, c - d));
    if (edge > 0) put(x, y, 4, 14, 32, edge);
  }
  ring(c * 0.82, Math.max(1.5, size * 0.035), 6, 0.18, 0.3, 0.95);
  ring(c * 0.62, Math.max(2, size * 0.07), 3, 0.45, -0.4, 1);
  // The glowing centre.
  for (let y = 0; y < size; y++) for (let x = 0; x < size; x++) {
    const d = Math.hypot(x + 0.5 - c, y + 0.5 - c) / (c * 0.42);
    if (d >= 1) continue;
    const t = 1 - d;
    const white = Math.max(0, 1 - d * 2);
    put(x, y, Math.round(255 * white), 230 + Math.round(25 * white), 255, Math.min(1, t * 1.4));
  }
  // Skia bitmaps are premultiplied.
  for (let i = 0; i < px.length; i += 4) {
    const a = px[i + 3] / 255;
    px[i] = Math.round(px[i] * a); px[i + 1] = Math.round(px[i + 1] * a); px[i + 2] = Math.round(px[i + 2] * a);
  }
  return px;
}

/** The app and tray icon. */
export function kyoraIcon(): NativeImage {
  if (!cached) cached = nativeImage.createFromBitmap(draw(256), { width: 256, height: 256 });
  return cached;
}

export function trayIcon(): NativeImage {
  return kyoraIcon().resize({ width: 32, height: 32, quality: 'best' });
}
