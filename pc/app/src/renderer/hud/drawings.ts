// The HUD's canvas drawings, statement for statement from the SwiftUI Canvas code:
// ArcCoreDrawing and WaveformCanvas (Hologram/ArcCore.swift), HexBackdropCanvas and ScanlinesCanvas
// (Hologram/HoloTheme.swift), and the presence hologram frame (Presence/PresenceManager.swift).
// Sizes are in points (CSS pixels); the canvases scale the context for the screen's pixel density.
import type { AssistantPhase } from '../../shared/types';
import { Holo, css, opacity, phaseColor, type RGBA } from './holoTheme';

type Ctx = CanvasRenderingContext2D;
const TAU = 2 * Math.PI;

// MARK: ArcCore -------------------------------------------------------------------------------------

interface Ring { radius: number; segments: number; gap: number; speed: number; width: number; opacity: number }

const RINGS: Ring[] = [
  { radius: 0.82, segments: 6, gap: 0.18, speed: 0.35, width: 3.0, opacity: 0.85 },
  { radius: 0.72, segments: 24, gap: 0.35, speed: -0.6, width: 2.0, opacity: 0.55 },
  { radius: 0.62, segments: 3, gap: 0.45, speed: 1.1, width: 5.0, opacity: 0.9 },
  { radius: 0.52, segments: 48, gap: 0.5, speed: -0.25, width: 1.2, opacity: 0.5 },
];

function activity(phase: AssistantPhase): number {
  switch (phase) {
    case 'asleep': return 0.15;
    case 'thinking': return 1.0;
    case 'listening': case 'speaking': return 0.6;
  }
}

export interface ArcCoreState { phase: AssistantPhase; level: number; time: number }

export function drawArcCore(ctx: Ctx, width: number, height: number, state: ArcCoreState) {
  const cx = width / 2, cy = height / 2;
  const base = Math.min(width, height) / 2;
  const color = phaseColor(state.phase);
  const act = activity(state.phase);
  const breathRate = state.phase === 'thinking' ? 4 : 1.6;
  const breath = 0.5 + 0.5 * Math.sin(state.time * breathRate);
  drawTicks(ctx, cx, cy, base, color, state.time);
  drawRings(ctx, cx, cy, base, color, state.time, act);
  const scale = 0.30 + 0.05 * breath + 0.12 * state.level;
  drawCore(ctx, cx, cy, base * scale, color, state.time, act);
}

function drawTicks(ctx: Ctx, cx: number, cy: number, base: number, color: RGBA, time: number) {
  const outer = base * 0.98, longInner = base * 0.88, shortInner = base * 0.93;
  const long = new Path2D(), short = new Path2D();
  for (let k = 0; k < 120; k++) {
    const angle = (k / 120) * TAU + time * 0.05;
    const isLong = k % 10 === 0;
    const path = isLong ? long : short;
    const inner = isLong ? longInner : shortInner;
    path.moveTo(cx + outer * Math.cos(angle), cy + outer * Math.sin(angle));
    path.lineTo(cx + inner * Math.cos(angle), cy + inner * Math.sin(angle));
  }
  ctx.lineCap = 'butt';
  ctx.strokeStyle = css(color, 0.7); ctx.lineWidth = 1.6; ctx.stroke(long);
  ctx.strokeStyle = css(color, 0.3); ctx.lineWidth = 0.8; ctx.stroke(short);
}

function drawRings(ctx: Ctx, cx: number, cy: number, base: number, color: RGBA, time: number, act: number) {
  ctx.lineCap = 'round';
  for (const ring of RINGS) {
    const radius = base * ring.radius;
    const segment = TAU / ring.segments;
    const sweep = segment * (1 - ring.gap);
    // Wrapped to one turn: the canvas takes angles as 32-bit floats, and seconds since 2001 times a
    // speed (about 10^8 radians) would lose the arc entirely (SwiftUI computes in doubles).
    const rotation = (time * ring.speed * act) % TAU;
    ctx.strokeStyle = css(color, ring.opacity);
    ctx.lineWidth = ring.width;
    for (let s = 0; s < ring.segments; s++) {
      const start = s * segment + rotation;
      ctx.beginPath();
      ctx.arc(cx, cy, radius, start, start + sweep, false);
      ctx.stroke();
    }
  }
}

function drawCore(ctx: Ctx, cx: number, cy: number, inner: number, color: RGBA, time: number, act: number) {
  const glowRadius = inner * 1.6;
  const g = ctx.createRadialGradient(cx, cy, 0, cx, cy, glowRadius);
  g.addColorStop(0, css(Holo.white, 0.95));
  g.addColorStop(0.5, css(color, 0.85));
  g.addColorStop(1, css(color, 0));
  ctx.fillStyle = g;
  ctx.beginPath();
  ctx.arc(cx, cy, glowRadius, 0, TAU);
  ctx.fill();
  // Triangular frame (an original motif).
  const spin = time * 0.2 * act;
  ctx.beginPath();
  for (let k = 0; k < 3; k++) {
    const angle = (k * TAU) / 3 - Math.PI / 2 + spin;
    const x = cx + inner * 1.05 * Math.cos(angle), y = cy + inner * 1.05 * Math.sin(angle);
    if (k === 0) ctx.moveTo(x, y); else ctx.lineTo(x, y);
  }
  ctx.closePath();
  ctx.lineJoin = 'miter';
  ctx.strokeStyle = css(Holo.white, 0.75);
  ctx.lineWidth = 1.5;
  ctx.stroke();
}

// MARK: Waveform -----------------------------------------------------------------------------------

export function drawWaveform(ctx: Ctx, width: number, height: number, level: number, color: RGBA, time: number) {
  const bars = 32;
  const w = width / bars;
  ctx.fillStyle = css(color, 0.85);
  ctx.beginPath();
  for (let i = 0; i < bars; i++) {
    const phase = (i / bars) * TAU;
    const wave = 0.5 + 0.5 * Math.sin(phase * 3 + time * 9);
    const h = Math.max(2, level * wave * height);
    const x = i * w + w * 0.2;
    roundRect(ctx, x, (height - h) / 2, w * 0.6, h, w * 0.3);
  }
  ctx.fill();
}

function roundRect(ctx: Ctx, x: number, y: number, w: number, h: number, r: number) {
  const radius = Math.min(r, w / 2, h / 2);
  ctx.roundRect(x, y, w, h, radius);
}

// MARK: Hex backdrop ------------------------------------------------------------------------------

export function drawHexBackdrop(ctx: Ctx, width: number, height: number, time: number) {
  const fx = width / 2, fy = height * 0.42;
  const reach = Math.max(width, height) * 0.75;
  const bg = ctx.createRadialGradient(fx, fy, 0, fx, fy, reach);
  bg.addColorStop(0, css({ r: 0.02, g: 0.10, b: 0.20, a: 1 }));
  bg.addColorStop(1, css(Holo.deep));
  ctx.fillStyle = bg;
  ctx.fillRect(0, 0, width, height);
  const r = 26;
  const w = r * 1.732;
  const falloff = width * 0.8;
  const hex = r * 0.92;
  const corners: [number, number][] = [];
  for (let k = 0; k < 6; k++) {
    const angle = (k * Math.PI) / 3 + Math.PI / 6;
    corners.push([hex * Math.cos(angle), hex * Math.sin(angle)]);
  }
  ctx.lineWidth = 1;
  ctx.lineJoin = 'miter';
  let row = 0;
  for (let y = 0; y < height + r; y += r * 1.5, row++) {
    for (let x = row % 2 === 0 ? 0 : w / 2; x < width + w; x += w) {
      const d = Math.hypot(x - fx, y - fy);
      const pulse = 0.5 + 0.5 * Math.sin(d / 60 - time * 1.4);
      const fade = Math.max(0, 1 - d / falloff);
      const alpha = 0.025 + 0.06 * pulse * fade;
      ctx.beginPath();
      ctx.moveTo(x + corners[0][0], y + corners[0][1]);
      for (let k = 1; k < 6; k++) ctx.lineTo(x + corners[k][0], y + corners[k][1]);
      ctx.closePath();
      ctx.strokeStyle = css(Holo.cyan, alpha);
      ctx.stroke();
    }
  }
}

// MARK: Scanlines ---------------------------------------------------------------------------------

export function drawScanlines(ctx: Ctx, width: number, height: number, time: number) {
  const spacing = 3;
  ctx.fillStyle = css(Holo.cyan, 0.035);
  ctx.beginPath();
  for (let y = (time * 12) % spacing; y < height; y += spacing) ctx.rect(0, y, width, 1);
  ctx.fill();
  // A slow bright sweep.
  const progress = (time * 0.25) % 1;
  const sweep = progress * (height + 200) - 100;
  const g = ctx.createLinearGradient(0, sweep, 0, sweep + 90);
  g.addColorStop(0, css(Holo.clear));
  g.addColorStop(0.5, css(Holo.cyan, 0.05));
  g.addColorStop(1, css(Holo.clear));
  ctx.fillStyle = g;
  ctx.fillRect(0, sweep, width, 90);
}

// MARK: Presence hologram (the floating tile; the iPad's picture-in-picture frame) ------------------

export interface PresenceState { phase: AssistantPhase; micMuted: boolean; isAwake: boolean; inputLevel: number; time: number }

/** The tile's own phase colours (UIColor in PresenceManager). */
function presenceColor(phase: AssistantPhase): RGBA {
  switch (phase) {
    case 'asleep': return { r: 0.75, g: 0.75, b: 0.75, a: 0.8 };
    case 'listening': return Holo.cyan;
    case 'thinking': return Holo.amber;
    case 'speaking': return Holo.white;
  }
}

function presenceStatus(s: PresenceState): string {
  switch (s.phase) {
    case 'asleep': return s.micMuted ? 'MIC OFF' : 'STANDBY';
    case 'listening': return 'LISTENING';
    case 'thinking': return 'THINKING';
    case 'speaking': return 'SPEAKING';
  }
}

/** One 480×270 frame. */
export function drawPresence(ctx: Ctx, s: PresenceState) {
  const width = 480, height = 270;
  ctx.fillStyle = css({ r: 0.01, g: 0.03, b: 0.08, a: 1 });
  ctx.fillRect(0, 0, width, height);
  const cx = 120, cy = height / 2;
  const color = presenceColor(s.phase);
  ctx.lineCap = 'round';
  const radii = [90, 72, 56];
  const segmentCounts = [6, 18, 3];
  const speeds = [0.4, -0.7, 1.2];
  ctx.strokeStyle = css(opacity({ ...color, a: 1 }, 0.85));
  for (let ring = 0; ring < radii.length; ring++) {
    const segments = segmentCounts[ring];
    const arcLength = (TAU / segments) * 0.65;
    ctx.lineWidth = ring === 2 ? 6 : 3;
    for (let segment = 0; segment < segments; segment++) {
      const start = (segment / segments) * TAU + ((s.time * speeds[ring]) % TAU);
      ctx.beginPath();
      ctx.arc(cx, cy, radii[ring], start, start + arcLength, false);
      ctx.stroke();
    }
  }
  const pulse = 6 * Math.sin(s.time * 2);
  const inner = 30 + pulse + s.inputLevel * 18;
  const g = ctx.createRadialGradient(cx, cy, 0, cx, cy, Math.max(0.1, inner * 1.8));
  g.addColorStop(0, css(Holo.white));
  g.addColorStop(0.5, css(color));
  g.addColorStop(1, css(color, 0));
  ctx.fillStyle = g;
  ctx.fillRect(0, 0, width, height);
  ctx.textBaseline = 'top';
  text(ctx, 'K.Y.O.R.A', 26, 700, css(color), 240, 70);
  text(ctx, presenceStatus(s), 18, 600, css({ r: 0.9, g: 0.9, b: 0.9, a: 1 }), 240, 112);
  const hint = s.isAwake ? '▶︎/❚❚ mic · ⤢ open' : 'say “Wake up Kyora”';
  text(ctx, hint, 13, 400, css({ r: 0.7, g: 0.95, b: 1, a: 0.8 }), 240, 150);
}

function text(ctx: Ctx, s: string, size: number, weight: number, color: string, x: number, y: number) {
  ctx.font = `${weight} ${size}px "JetBrains Mono", "Pretendard Variable", monospace`;
  ctx.fillStyle = color;
  ctx.fillText(s, x, y);
}
