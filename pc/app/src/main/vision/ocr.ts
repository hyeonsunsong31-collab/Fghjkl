// Reading text in a picture (the iPad's VNRecognizeTextRequest, Korean and English): PaddleOCR's
// PP-OCRv5 — a detector that finds where the text is (DB, a probability map) and a recogniser that
// reads each piece (CTC over 11,945 characters: every Hangul syllable, Latin letters, digits and
// signs). This file holds the steps around the two networks, as PaddleOCR does them: the detector's
// input, finding the boxes in its map, cutting each box out straight, the recogniser's input, and
// decoding what it read. The networks run in ocrRunner.ts.

/** A picture's pixels, 4 bytes each (the order named), row after row. */
export interface Picture { width: number; height: number; data: Uint8Array; order: 'rgba' | 'bgra' }

/** A text box: four corners clockwise from the top left, in the picture's pixels. */
export type Quad = [[number, number], [number, number], [number, number], [number, number]];

export interface ReadLine { text: string; score: number; box: Quad }

// MARK: The recogniser's characters --------------------------------------------------------------------

/** The characters of PaddleOCR's inference.yml (PostProcess.character_dict, YAML single-quoted where
 *  needed), with CTC's blank first and the space last, as CTCLabelDecode builds them. */
export function ctcCharacters(inferenceYml: string): string[] {
  const at = inferenceYml.indexOf('character_dict:');
  if (at < 0) throw new Error('no character_dict in the recogniser configuration');
  const chars: string[] = [];
  for (const line of inferenceYml.slice(at).split(/\r?\n/).slice(1)) {
    if (!line.trim()) continue;
    const m = /^\s+- (.*)$/.exec(line);
    if (!m) break;
    let v = m[1];
    if (v.length >= 2 && v.startsWith("'") && v.endsWith("'")) v = v.slice(1, -1).replace(/''/g, "'");
    else if (v.length >= 2 && v.startsWith('"') && v.endsWith('"')) v = JSON.parse(v) as string;
    chars.push(v);
  }
  if (!chars.length) throw new Error('an empty character_dict');
  return ['', ...chars, ' '];
}

// MARK: The detector ----------------------------------------------------------------------------------

/** DetResizeForTest: the longest side to `maxSide`, both sides rounded to multiples of 32. */
export function detectorSize(width: number, height: number, maxSide: number): { width: number; height: number } {
  const ratio = Math.min(1, maxSide / Math.max(width, height));
  // Python's round() (PaddleOCR's): halves go to the even neighbour.
  const half = (v: number) => { const f = Math.floor(v), d = v - f; return d > 0.5 || (d === 0.5 && f % 2 === 1) ? f + 1 : f; };
  const round32 = (v: number) => Math.max(32, half(v / 32) * 32);
  return { width: round32(width * ratio), height: round32(height * ratio) };
}

/** NormalizeImage on PaddleOCR's BGR picture (ImageNet mean and deviation, in that channel order), CHW. */
export function detectorInput(p: Picture, size: { width: number; height: number }): Float32Array {
  const { width: W, height: H } = size;
  const out = new Float32Array(3 * W * H);
  const mean = [0.485, 0.456, 0.406], std = [0.229, 0.224, 0.225];
  // Channel c of the BGR picture, as offsets into the pixel.
  const offset = p.order === 'rgba' ? [2, 1, 0] : [0, 1, 2];
  const sx = p.width / W, sy = p.height / H;
  for (let y = 0; y < H; y++) {
    const fy = Math.min(p.height - 1, Math.max(0, (y + 0.5) * sy - 0.5));
    const y0 = Math.floor(fy), y1 = Math.min(p.height - 1, y0 + 1), wy = fy - y0;
    for (let x = 0; x < W; x++) {
      const fx = Math.min(p.width - 1, Math.max(0, (x + 0.5) * sx - 0.5));
      const x0 = Math.floor(fx), x1 = Math.min(p.width - 1, x0 + 1), wx = fx - x0;
      const i00 = (y0 * p.width + x0) * 4, i01 = (y0 * p.width + x1) * 4, i10 = (y1 * p.width + x0) * 4, i11 = (y1 * p.width + x1) * 4;
      for (let c = 0; c < 3; c++) {
        const o = offset[c];
        const v = (p.data[i00 + o] * (1 - wx) + p.data[i01 + o] * wx) * (1 - wy) + (p.data[i10 + o] * (1 - wx) + p.data[i11 + o] * wx) * wy;
        out[c * W * H + y * W + x] = (v / 255 - mean[c]) / std[c];
      }
    }
  }
  return out;
}

interface Rect { cx: number; cy: number; w: number; h: number; angle: number }

/** The corners of a rotated rectangle, clockwise from the top left (get_mini_boxes' order). */
function corners(r: Rect): Quad {
  const c = Math.cos(r.angle), s = Math.sin(r.angle);
  const hw = r.w / 2, hh = r.h / 2;
  const pts: [number, number][] = [[-hw, -hh], [hw, -hh], [hw, hh], [-hw, hh]].map(([x, y]) => [r.cx + x * c - y * s, r.cy + x * s + y * c]);
  // Top left first: the two leftmost points, the upper of them; then clockwise.
  pts.sort((a, b) => a[0] - b[0]);
  const [l1, l2, r1, r2] = pts;
  const [tl, bl] = l1[1] <= l2[1] ? [l1, l2] : [l2, l1];
  const [tr, br] = r1[1] <= r2[1] ? [r1, r2] : [r2, r1];
  return [tl, tr, br, bl];
}

/** The smallest rectangle around the points (rotating calipers over their convex hull). */
function minAreaRect(points: [number, number][]): Rect {
  const hull = convexHull(points);
  if (hull.length < 3) {
    const xs = points.map((p) => p[0]), ys = points.map((p) => p[1]);
    const x0 = Math.min(...xs), x1 = Math.max(...xs), y0 = Math.min(...ys), y1 = Math.max(...ys);
    return { cx: (x0 + x1) / 2, cy: (y0 + y1) / 2, w: x1 - x0, h: y1 - y0, angle: 0 };
  }
  let best: Rect | null = null;
  let bestArea = Infinity;
  for (let i = 0; i < hull.length; i++) {
    const [ax, ay] = hull[i], [bx, by] = hull[(i + 1) % hull.length];
    const len = Math.hypot(bx - ax, by - ay);
    if (len === 0) continue;
    const ux = (bx - ax) / len, uy = (by - ay) / len; // along the edge
    let minU = Infinity, maxU = -Infinity, minV = Infinity, maxV = -Infinity;
    for (const [px, py] of hull) {
      const u = px * ux + py * uy, v = -px * uy + py * ux;
      if (u < minU) minU = u; if (u > maxU) maxU = u;
      if (v < minV) minV = v; if (v > maxV) maxV = v;
    }
    const area = (maxU - minU) * (maxV - minV);
    if (area < bestArea) {
      bestArea = area;
      const cu = (minU + maxU) / 2, cv = (minV + maxV) / 2;
      best = { cx: cu * ux - cv * uy, cy: cu * uy + cv * ux, w: maxU - minU, h: maxV - minV, angle: Math.atan2(uy, ux) };
    }
  }
  const r = best!;
  // The long side along the text: an angle within ±45°.
  if (r.angle > Math.PI / 4) return { cx: r.cx, cy: r.cy, w: r.h, h: r.w, angle: r.angle - Math.PI / 2 };
  if (r.angle < -Math.PI / 4) return { cx: r.cx, cy: r.cy, w: r.h, h: r.w, angle: r.angle + Math.PI / 2 };
  if (r.angle > Math.PI * 3 / 4 || r.angle < -Math.PI * 3 / 4) return { ...r, angle: r.angle > 0 ? r.angle - Math.PI : r.angle + Math.PI };
  return r;
}

function convexHull(points: [number, number][]): [number, number][] {
  const pts = [...points].sort((a, b) => a[0] - b[0] || a[1] - b[1]);
  if (pts.length < 3) return pts;
  const cross = (o: [number, number], a: [number, number], b: [number, number]) => (a[0] - o[0]) * (b[1] - o[1]) - (a[1] - o[1]) * (b[0] - o[0]);
  const lower: [number, number][] = [];
  for (const p of pts) {
    while (lower.length >= 2 && cross(lower[lower.length - 2], lower[lower.length - 1], p) <= 0) lower.pop();
    lower.push(p);
  }
  const upper: [number, number][] = [];
  for (let i = pts.length - 1; i >= 0; i--) {
    const p = pts[i];
    while (upper.length >= 2 && cross(upper[upper.length - 2], upper[upper.length - 1], p) <= 0) upper.pop();
    upper.push(p);
  }
  upper.pop(); lower.pop();
  return lower.concat(upper);
}

/** DBPostProcess: the boxes in the detector's probability map (thresh 0.3, box_thresh 0.6, unclip 1.5),
 *  in the picture's pixels. */
export function detectBoxes(map: Float32Array, mapWidth: number, mapHeight: number, pictureWidth: number, pictureHeight: number,
  options: { thresh?: number; boxThresh?: number; unclip?: number; maxCandidates?: number } = {}): Quad[] {
  const thresh = options.thresh ?? 0.3, boxThresh = options.boxThresh ?? 0.6, unclip = options.unclip ?? 1.5;
  const maxCandidates = options.maxCandidates ?? 1000;
  const W = mapWidth, H = mapHeight;
  const label = new Int32Array(W * H);
  const boxes: Quad[] = [];
  const queue = new Int32Array(W * H);
  let candidates = 0;
  for (let start = 0; start < W * H && candidates < maxCandidates; start++) {
    if (label[start] !== 0 || map[start] <= thresh) continue;
    candidates++;
    // One blob of text (8-connected): its edge pixels make the outline.
    let head = 0, tail = 0;
    queue[tail++] = start;
    label[start] = candidates;
    const edge: [number, number][] = [];
    while (head < tail) {
      const i = queue[head++];
      const x = i % W, y = (i - x) / W;
      let onEdge = false;
      for (let dy = -1; dy <= 1; dy++) {
        for (let dx = -1; dx <= 1; dx++) {
          if (!dx && !dy) continue;
          const nx = x + dx, ny = y + dy;
          if (nx < 0 || ny < 0 || nx >= W || ny >= H) { onEdge = true; continue; }
          const j = ny * W + nx;
          if (map[j] <= thresh) { onEdge = true; continue; }
          if (label[j] === 0) { label[j] = candidates; queue[tail++] = j; }
        }
      }
      if (onEdge) edge.push([x, y], [x + 1, y], [x, y + 1], [x + 1, y + 1]);
    }
    if (edge.length < 4) continue;
    const rect = minAreaRect(edge);
    if (Math.min(rect.w, rect.h) < 3) continue;
    // box_score_fast: the mean probability inside the box.
    const score = meanInside(map, W, H, rect);
    if (score < boxThresh) continue;
    // Unclip: grow the box by area × ratio / perimeter on every side.
    const d = (rect.w * rect.h * unclip) / (2 * (rect.w + rect.h));
    const grown: Rect = { ...rect, w: rect.w + 2 * d, h: rect.h + 2 * d };
    if (Math.min(grown.w, grown.h) < 5) continue;
    const sx = pictureWidth / W, sy = pictureHeight / H;
    const q = corners(grown).map(([x, y]) => [
      Math.min(pictureWidth, Math.max(0, x * sx)), Math.min(pictureHeight, Math.max(0, y * sy)),
    ]) as Quad;
    const bw = Math.hypot(q[1][0] - q[0][0], q[1][1] - q[0][1]), bh = Math.hypot(q[3][0] - q[0][0], q[3][1] - q[0][1]);
    if (bw <= 3 || bh <= 3) continue;
    boxes.push(q);
  }
  return boxes;
}

function meanInside(map: Float32Array, W: number, H: number, r: Rect): number {
  const c = Math.cos(r.angle), s = Math.sin(r.angle);
  const ext = Math.abs(r.w / 2 * c) + Math.abs(r.h / 2 * s), eyt = Math.abs(r.w / 2 * s) + Math.abs(r.h / 2 * c);
  const x0 = Math.max(0, Math.floor(r.cx - ext)), x1 = Math.min(W - 1, Math.ceil(r.cx + ext));
  const y0 = Math.max(0, Math.floor(r.cy - eyt)), y1 = Math.min(H - 1, Math.ceil(r.cy + eyt));
  let sum = 0, n = 0;
  for (let y = y0; y <= y1; y++) {
    for (let x = x0; x <= x1; x++) {
      const dx = x + 0.5 - r.cx, dy = y + 0.5 - r.cy;
      const u = dx * c + dy * s, v = -dx * s + dy * c;
      if (Math.abs(u) <= r.w / 2 && Math.abs(v) <= r.h / 2) { sum += map[y * W + x]; n++; }
    }
  }
  return n ? sum / n : 0;
}

// MARK: The recogniser ---------------------------------------------------------------------------------

export const REC_HEIGHT = 48;
/** RecResizeImg's [3, 48, 320]: no batch is narrower than 320 / 48. */
export const REC_MIN_RATIO = 320 / 48;

/** The box straightened out (get_rotate_crop_image) and turned upright when it stands tall: its width
 *  over its height. */
export function boxRatio(q: Quad): number {
  const w = Math.max(Math.hypot(q[1][0] - q[0][0], q[1][1] - q[0][1]), Math.hypot(q[2][0] - q[3][0], q[2][1] - q[3][1]));
  const h = Math.max(Math.hypot(q[3][0] - q[0][0], q[3][1] - q[0][1]), Math.hypot(q[2][0] - q[1][0], q[2][1] - q[1][1]));
  const r = w / Math.max(1, h);
  return r < 1 / 1.5 ? 1 / r : r;
}

/** The recogniser's input for some boxes of a picture: each box cut out straight, 48 high, normalised to
 *  −1…1 in BGR order, left-aligned in a batch as wide as the widest (the rest 0), NCHW. */
export function recogniserInput(p: Picture, boxes: Quad[]): { data: Float32Array; width: number } {
  const ratio = Math.max(REC_MIN_RATIO, ...boxes.map(boxRatio));
  const W = Math.ceil(REC_HEIGHT * ratio);
  const H = REC_HEIGHT;
  const out = new Float32Array(boxes.length * 3 * H * W);
  const offset = p.order === 'rgba' ? [2, 1, 0] : [0, 1, 2];
  boxes.forEach((q, n) => {
    let [a, b, , d] = q;
    let w = Math.max(Math.hypot(q[1][0] - q[0][0], q[1][1] - q[0][1]), Math.hypot(q[2][0] - q[3][0], q[2][1] - q[3][1]));
    let h = Math.max(Math.hypot(q[3][0] - q[0][0], q[3][1] - q[0][1]), Math.hypot(q[2][0] - q[1][0], q[2][1] - q[1][1]));
    // Text standing up (taller than 1.5 × its width) is turned to read left to right.
    if (h / Math.max(1, w) >= 1.5) {
      [a, b, d] = [q[1], q[2], q[0]];
      [w, h] = [h, w];
    }
    const cw = Math.min(W, Math.max(1, Math.ceil(H * w / Math.max(1, h))));
    const ux = (b[0] - a[0]) / cw, uy = (b[1] - a[1]) / cw; // one output column along the box
    const vx = (d[0] - a[0]) / H, vy = (d[1] - a[1]) / H;   // one output row across it
    const base = n * 3 * H * W;
    for (let y = 0; y < H; y++) {
      for (let x = 0; x < cw; x++) {
        const fx = a[0] + (x + 0.5) * ux + (y + 0.5) * vx - 0.5;
        const fy = a[1] + (x + 0.5) * uy + (y + 0.5) * vy - 0.5;
        const px = Math.min(p.width - 1, Math.max(0, fx)), py = Math.min(p.height - 1, Math.max(0, fy));
        const x0 = Math.floor(px), y0 = Math.floor(py), x1 = Math.min(p.width - 1, x0 + 1), y1 = Math.min(p.height - 1, y0 + 1);
        const wx = px - x0, wy = py - y0;
        const i00 = (y0 * p.width + x0) * 4, i01 = (y0 * p.width + x1) * 4, i10 = (y1 * p.width + x0) * 4, i11 = (y1 * p.width + x1) * 4;
        for (let c = 0; c < 3; c++) {
          const o = offset[c];
          const v = (p.data[i00 + o] * (1 - wx) + p.data[i01 + o] * wx) * (1 - wy) + (p.data[i10 + o] * (1 - wx) + p.data[i11 + o] * wx) * wy;
          out[base + c * H * W + y * W + x] = (v / 255 - 0.5) / 0.5;
        }
      }
    }
  });
  return { data: out, width: W };
}

/** CTCLabelDecode (greedy): the best character at each step, repeats and blanks dropped; the score is
 *  the mean probability of the characters kept. */
export function ctcDecode(probs: Float32Array, steps: number, classes: number, characters: string[], item = 0): { text: string; score: number } {
  let text = '';
  let sum = 0, kept = 0, last = -1;
  const base = item * steps * classes;
  for (let t = 0; t < steps; t++) {
    let best = 0, bestP = -Infinity;
    const row = base + t * classes;
    for (let k = 0; k < classes; k++) {
      const v = probs[row + k];
      if (v > bestP) { bestP = v; best = k; }
    }
    if (best !== 0 && best !== last) {
      text += characters[best] ?? '';
      sum += bestP;
      kept++;
    }
    last = best;
  }
  return { text: text.normalize('NFC'), score: kept ? sum / kept : 0 };
}

// MARK: Reading order -----------------------------------------------------------------------------------

/** The pieces read in a picture as lines, top to bottom (pieces side by side on one line joined, left to
 *  right), as Vision's reading order was (top to bottom, then left to right, within 2 % of the height). */
export function readingOrder(pieces: ReadLine[], pictureHeight: number): ReadLine[] {
  const items = pieces.map((p) => {
    const ys = p.box.map((c) => c[1]), xs = p.box.map((c) => c[0]);
    return { p, top: Math.min(...ys), bottom: Math.max(...ys), mid: (Math.min(...ys) + Math.max(...ys)) / 2, left: Math.min(...xs) };
  });
  items.sort((a, b) => (Math.abs(a.mid - b.mid) > pictureHeight * 0.02 ? a.mid - b.mid : a.left - b.left));
  const lines: (typeof items)[] = [];
  for (const it of items) {
    const line = lines.find((l) => {
      const h = Math.min(...l.map((x) => x.bottom - x.top), it.bottom - it.top);
      const mid = l.reduce((s, x) => s + x.mid, 0) / l.length;
      return Math.abs(mid - it.mid) < h * 0.5;
    });
    if (line) line.push(it); else lines.push([it]);
  }
  lines.sort((a, b) => Math.min(...a.map((x) => x.mid)) - Math.min(...b.map((x) => x.mid)));
  return lines.map((l) => {
    l.sort((a, b) => a.left - b.left);
    const xs = l.flatMap((x) => x.p.box.map((c) => c[0])), ys = l.flatMap((x) => x.p.box.map((c) => c[1]));
    const box: Quad = [[Math.min(...xs), Math.min(...ys)], [Math.max(...xs), Math.min(...ys)], [Math.max(...xs), Math.max(...ys)], [Math.min(...xs), Math.max(...ys)]];
    const chars = l.reduce((s, x) => s + x.p.text.length, 0);
    const score = chars ? l.reduce((s, x) => s + x.p.score * x.p.text.length, 0) / chars : 0;
    return { text: l.map((x) => x.p.text).join(' '), score, box };
  });
}
