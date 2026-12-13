// VideoCompositor.swift on a canvas: each frame put together the way the iPad drew it with Core
// Graphics — the rendered picture (enlarged crisp for pixel art, smooth otherwise), a photograph's
// slowly drifting crop, the flat style's vector operations (anti-aliased, even-odd fills, gradients,
// round joins), the fade, and the text: titles, captions, subtitles and credits with their band,
// shadow or outline.
import { decodeFlatOps, type FlatOp, type FlatPaint, type VideoCrop, type VideoOverlay } from '../../shared/video';

type Ctx = CanvasRenderingContext2D | OffscreenCanvasRenderingContext2D;
type Drawable = CanvasImageSource & { width: number; height: number };

const clamp = (v: number) => Math.min(Math.max(v, 0), 1);

/** CGColor(srgbRed:…) of a VColor (0…1 each, clamped). */
export function cssColor(c: [number, number, number, number]): string {
  return `rgba(${Math.round(clamp(c[0]) * 255)}, ${Math.round(clamp(c[1]) * 255)}, ${Math.round(clamp(c[2]) * 255)}, ${clamp(c[3])})`;
}

function paintStyle(ctx: Ctx, p: FlatPaint): string | CanvasGradient {
  switch (p.type) {
    case 'solid': return cssColor(p.color);
    case 'linear': {
      // Core Graphics draws before the start and after the end (the canvas pads the same way).
      const g = ctx.createLinearGradient(p.x0, p.y0, p.x1, p.y1);
      g.addColorStop(0, cssColor(p.a));
      g.addColorStop(1, cssColor(p.b));
      return g;
    }
    case 'radial': {
      const g = ctx.createRadialGradient(p.cx, p.cy, 0, p.cx, p.cy, Math.max(p.r, 0.0001));
      g.addColorStop(0, cssColor(p.a));
      g.addColorStop(1, cssColor(p.b));
      return g;
    }
  }
}

/** VideoCompositor.drawFlat: the 2D cartoon style's operations, at scale 1. */
export function drawFlat(ctx: Ctx, ops: FlatOp[]) {
  ctx.lineJoin = 'round';
  ctx.lineCap = 'round';
  for (const op of ops) {
    const path = new Path2D();
    for (const c of op.contours) {
      if (c.length < 2) continue;
      path.moveTo(c[0]!, c[1]!);
      for (let i = 2; i + 1 < c.length; i += 2) path.lineTo(c[i]!, c[i + 1]!);
      if (op.fill || op.closed) path.closePath();
    }
    if (op.fill) {
      ctx.fillStyle = paintStyle(ctx, op.paint);
      ctx.fill(path, 'evenodd');
    } else {
      if (op.paint.type !== 'solid') continue;
      ctx.strokeStyle = cssColor(op.paint.color);
      ctx.lineWidth = Math.max(op.width, 0.5);
      ctx.stroke(path);
    }
  }
}

export function drawFlatWords(ctx: Ctx, words: Uint8Array) { drawFlat(ctx, decodeFlatOps(words)); }

/** VideoCompositor.drawFill: an image over the whole frame, aspect-filled, crisp or smooth. */
export function drawFill(ctx: Ctx, image: Drawable, width: number, height: number, crisp: boolean) {
  const scale = Math.max(width / image.width, height / image.height);
  const w = image.width * scale;
  const h = image.height * scale;
  ctx.imageSmoothingEnabled = !crisp;
  if (!crisp) ctx.imageSmoothingQuality = 'high';
  ctx.drawImage(image, (width - w) / 2, (height - h) / 2, w, h);
  ctx.imageSmoothingEnabled = true;
}

/** VideoCompositor.drawCrop: the part `crop` (in picture pixels) of a photograph over the whole frame. */
export function drawCrop(ctx: Ctx, image: Drawable, crop: VideoCrop, width: number) {
  const scale = width / Math.max(crop.width, 1);
  ctx.imageSmoothingEnabled = true;
  ctx.imageSmoothingQuality = 'high';
  ctx.drawImage(image, -crop.x * scale, -crop.y * scale, image.width * scale, image.height * scale);
}

/** VideoCompositor.drawFade: black or white over the picture. */
export function drawFade(ctx: Ctx, amount: number, white: boolean, width: number, height: number) {
  if (amount <= 0.001) return;
  const v = white ? 255 : 0;
  ctx.fillStyle = `rgba(${v}, ${v}, ${v}, ${clamp(amount)})`;
  ctx.fillRect(0, 0, width, height);
}

// Text ---------------------------------------------------------------------------------------------------

/** The iPad's system font (heavy for bold, semibold otherwise; rounded for titles) on the PC. */
export function overlayFont(kind: VideoOverlay['kind'], bold: boolean, size: number): string {
  const weight = bold ? 800 : 600;
  const family = kind === 'title' ? '"Nunito", "Pretendard Variable", sans-serif' : '"Pretendard Variable", "Segoe UI", sans-serif';
  return `${weight} ${size}px ${family}`;
}

/** NSString's word wrapping inside the box, for lines the Core's estimate left too wide. */
export function fitLines(ctx: Ctx, lines: string[], width: number): string[] {
  const out: string[] = [];
  for (const line of lines) {
    if (ctx.measureText(line).width <= width) { out.push(line); continue; }
    let current = '';
    for (const word of line.split(' ')) {
      const next = current ? `${current} ${word}` : word;
      if (current && ctx.measureText(next).width > width) {
        out.push(current);
        current = word;
      } else {
        current = next;
      }
      // A single word wider than the box breaks between letters.
      while (ctx.measureText(current).width > width && current.length > 1) {
        let cut = current.length - 1;
        while (cut > 1 && ctx.measureText(current.slice(0, cut)).width > width) cut--;
        out.push(current.slice(0, cut));
        current = current.slice(cut);
      }
    }
    out.push(current);
  }
  return out;
}

/** VideoCompositor.drawOverlays: titles, captions, subtitles and credits, faded by their own timing. */
export function drawOverlays(ctx: Ctx, overlays: VideoOverlay[]) {
  for (const o of overlays) {
    if (o.opacity <= 0.01) continue;
    const box = o.box;
    const size = box.fontSize;
    const alpha = o.opacity;
    const align: CanvasTextAlign = box.alignment < 0.25 ? 'left' : box.alignment > 0.75 ? 'right' : 'center';
    ctx.save();
    ctx.font = overlayFont(o.kind, box.bold, size);
    ctx.textAlign = align;
    ctx.textBaseline = 'alphabetic';
    const lines = fitLines(ctx, o.lines, box.width);
    const m = ctx.measureText('Hg가');
    const ascent = m.fontBoundingBoxAscent || size * 0.95;
    const descent = m.fontBoundingBoxDescent || size * 0.25;
    const lineHeight = ascent + descent;
    const spacing = size * 0.12;
    const measuredHeight = lines.length * lineHeight + Math.max(lines.length - 1, 0) * spacing;
    let measuredWidth = 0;
    for (const line of lines) measuredWidth = Math.max(measuredWidth, ctx.measureText(line).width);
    // Text sits at the bottom of caption and subtitle boxes, in the middle of the others.
    const bottomAligned = o.kind === 'subtitle' || o.kind === 'caption';
    const top = bottomAligned ? box.y + box.height - measuredHeight : box.y + box.height / 2 - measuredHeight / 2;
    if (box.backdrop) {
      const padX = size * 0.6;
      const padY = size * 0.35;
      const bandW = Math.min(measuredWidth, box.width) + padX * 2;
      const bandX = align === 'center' ? box.x + box.width / 2 - bandW / 2 : box.x - padX;
      ctx.fillStyle = `rgba(0, ${Math.round(0.03 * 255)}, ${Math.round(0.08 * 255)}, ${0.55 * alpha})`;
      ctx.beginPath();
      ctx.roundRect(bandX, top - padY, bandW, measuredHeight + padY * 2, size * 0.3);
      ctx.fill();
    }
    if (box.shadow) {
      ctx.shadowColor = `rgba(0, 0, 0, ${0.6 * alpha})`;
      ctx.shadowBlur = size * 0.18;
      ctx.shadowOffsetX = 0;
      ctx.shadowOffsetY = size * 0.05;
    }
    const x = align === 'left' ? box.x : align === 'right' ? box.x + box.width : box.x + box.width / 2;
    lines.forEach((line, i) => {
      const y = top + i * (lineHeight + spacing) + ascent;
      if (box.outline) {
        // NSAttributedString's stroke width 22 (per cent of the font size), drawn under the letters.
        ctx.lineJoin = 'round';
        ctx.lineWidth = size * 0.22;
        ctx.strokeStyle = `rgba(0, 0, 0, ${0.85 * alpha})`;
        ctx.strokeText(line, x, y);
      }
      ctx.fillStyle = `rgba(255, 255, 255, ${alpha})`;
      ctx.fillText(line, x, y);
    });
    ctx.restore();
  }
}
