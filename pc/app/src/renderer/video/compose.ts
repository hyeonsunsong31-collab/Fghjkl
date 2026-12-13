// VideoCompositor.swift on a canvas: each frame put together the way the iPad drew it with Core
// Graphics — the rendered picture (enlarged crisp for pixel art, smooth otherwise), a photograph's
// slowly drifting crop, the flat style's vector operations (anti-aliased, even-odd fills, gradients,
// round joins), the fade, and the text: titles, captions, subtitles and credits with their band,
// shadow or outline.
import { decodeFlatOps, type FlatOp, type FlatPaint, type GpuParticle, type GpuSky, type VideoCrop, type VideoOverlay } from '../../shared/video';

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

// The 3D styles' sky and effects (VideoCompositor.drawSky / drawParticles) --------------------------------

const floats = (b: Uint8Array) => (b.byteOffset % 4 === 0 ? new Float32Array(b.buffer, b.byteOffset, b.byteLength >> 2) : new Float32Array(b.slice().buffer));

/** SoftRaster3D.filmic: a gentle filmic tone curve (0…∞ to 0…1, keeps mid-tones). */
export function filmic(x: number): number {
  const v = Math.max(x, 0);
  const a = v * (2.51 * v + 0.03);
  const b = v * (2.43 * v + 0.59) + 0.14;
  return Math.min(a / b, 1);
}

/** SoftRaster3D.shoulder: display values kept, highlights rolled off above 0.78. */
export function shoulder(x: number): number {
  const knee = 0.78;
  if (x <= knee) return Math.max(x, 0);
  return knee + (1 - knee) * (1 - Math.exp(-(x - knee) / (1 - knee)));
}

/** The Core's sky light (three floats a pixel) exposed and toned into display bytes, as drawSky did. */
export function skyPixels(rgb: Float32Array, width: number, height: number, exposure: number, linear: boolean): Uint8ClampedArray {
  const out = new Uint8ClampedArray(width * height * 4);
  const byte = (v: number) => Math.floor(Math.min(Math.max(v, 0), 1) * 255);
  for (let i = 0; i < width * height; i++) {
    let r = rgb[i * 3]! * exposure;
    let g = rgb[i * 3 + 1]! * exposure;
    let b = rgb[i * 3 + 2]! * exposure;
    if (linear) {
      r = Math.pow(filmic(r), 1 / 2.2);
      g = Math.pow(filmic(g), 1 / 2.2);
      b = Math.pow(filmic(b), 1 / 2.2);
    } else {
      r = shoulder(r);
      g = shoulder(g);
      b = shoulder(b);
    }
    out[i * 4] = byte(r);
    out[i * 4 + 1] = byte(g);
    out[i * 4 + 2] = byte(b);
    out[i * 4 + 3] = 255;
  }
  return out;
}

function disc(ctx: Ctx, x: number, y: number, r: number, style: string) {
  ctx.fillStyle = style;
  ctx.beginPath();
  ctx.arc(x, y, Math.max(r, 0), 0, Math.PI * 2);
  ctx.fill();
}

/**
 * VideoCompositor.drawSky: gradient, sun glow, clouds and light shafts worked out at low resolution
 * by the Core (they are soft), enlarged smoothly, then stars, sun and moon drawn crisp.
 */
export function drawSky(ctx: Ctx, sky: GpuSky, exposure: number, width: number, height: number, scratch: HTMLCanvasElement) {
  if (scratch.width !== sky.width || scratch.height !== sky.height) { scratch.width = sky.width; scratch.height = sky.height; }
  const pixels = skyPixels(floats(sky.rgb), sky.width, sky.height, exposure, sky.linear);
  scratch.getContext('2d')!.putImageData(new ImageData(pixels as Uint8ClampedArray<ArrayBuffer>, sky.width, sky.height), 0, 0);
  ctx.imageSmoothingEnabled = true;
  ctx.imageSmoothingQuality = 'high';
  ctx.drawImage(scratch, 0, 0, width, height);
  // Stars fixed in the sky, so they stay put while the camera moves.
  const stars = floats(sky.stars);
  for (let i = 0; i + 3 < stars.length; i += 4) disc(ctx, stars[i]!, stars[i + 1]!, stars[i + 2]! / 2, `rgba(255, 255, 242.25, ${stars[i + 3]})`);
  if (sky.sun) {
    const [x, y, r, cr, cg, cb] = sky.sun as [number, number, number, number, number, number];
    disc(ctx, x, y, r, `rgb(${cr * 255}, ${cg * 255}, ${cb * 255})`);
  }
  if (sky.moon) {
    const [x, y, r] = sky.moon as [number, number, number];
    disc(ctx, x, y, r, 'rgb(242.25, 242.25, 224.4)');
    const crater = 'rgb(209.1, 209.1, 193.8)';
    disc(ctx, x - r * 0.45 + r * 0.21, y - r * 0.3 + r * 0.21, r * 0.21, crater);
    disc(ctx, x + r * 0.15 + r * 0.15, y + r * 0.2 + r * 0.15, r * 0.15, crater);
  }
}

/** VideoCompositor.drawParticles: sparkles, smoke, splashes and weather, placed on screen by the Core. */
export function drawParticles(ctx: Ctx, particles: GpuParticle[]) {
  for (const p of particles) {
    const [r, g, b] = p.color.map((v) => Math.round(clamp(v) * 255)) as [number, number, number];
    if (p.solid) {
      disc(ctx, p.x, p.y, p.r, `rgba(${r}, ${g}, ${b}, ${p.alpha})`);
      continue;
    }
    const gradient = ctx.createRadialGradient(p.x, p.y, 0, p.x, p.y, Math.max(p.r, 0.0001));
    gradient.addColorStop(0, `rgba(${r}, ${g}, ${b}, ${p.alpha})`);
    gradient.addColorStop(1, `rgba(${r}, ${g}, ${b}, 0)`);
    ctx.save();
    ctx.globalCompositeOperation = p.additive ? 'lighter' : 'source-over';
    ctx.fillStyle = gradient;
    ctx.beginPath();
    ctx.arc(p.x, p.y, p.r, 0, Math.PI * 2);
    ctx.fill();
    ctx.restore();
  }
}
