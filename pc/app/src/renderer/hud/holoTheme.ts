// The holographic design language (Hologram/HoloTheme.swift): colours, phase colours, fonts and the
// stacked glow, as values the canvases and the components share.
import type { AssistantPhase } from '../../shared/types';

/** An sRGB colour with alpha, components 0…1 (SwiftUI's Color(red:green:blue:) and .opacity). */
export interface RGBA { r: number; g: number; b: number; a: number }

const rgb = (r: number, g: number, b: number, a = 1): RGBA => ({ r, g, b, a });

export const Holo = {
  cyan: rgb(0.0, 0.90, 1.0),
  ice: rgb(0.70, 0.95, 1.0),
  amber: rgb(1.0, 0.72, 0.25),
  red: rgb(1.0, 0.30, 0.32),
  green: rgb(0.30, 1.0, 0.62),
  deep: rgb(0.008, 0.024, 0.065),
  panel: rgb(0.02, 0.09, 0.16, 0.55),
  white: rgb(1, 1, 1),
  clear: rgb(0, 0, 0, 0),
} as const;

/** `color.opacity(x)`: SwiftUI multiplies the alpha. */
export function opacity(c: RGBA, x: number): RGBA { return { ...c, a: c.a * x }; }

/** A CSS / canvas colour string. */
export function css(c: RGBA, x = 1): string {
  const f = (v: number) => Math.round(v * 255 * 1000) / 1000;
  return `rgba(${f(c.r)}, ${f(c.g)}, ${f(c.b)}, ${Math.round(c.a * x * 10000) / 10000})`;
}

export function phaseColor(phase: AssistantPhase): RGBA {
  switch (phase) {
    case 'asleep': return opacity(Holo.ice, 0.55);
    case 'listening': return Holo.cyan;
    case 'thinking': return Holo.amber;
    case 'speaking': return Holo.white;
  }
}

/**
 * HoloGlow: three stacked additive shadows (radius × 0.25 / 0.7 / 1.6 at 0.85 / 0.55 / 0.30).
 * A SwiftUI shadow radius is a Gaussian deviation; a CSS blur length is twice that.
 */
export function glowFilter(c: RGBA, radius = 8): string {
  const layer = (k: number, a: number) => `drop-shadow(0 0 ${(radius * k * 2).toFixed(2)}px ${css(c, a)})`;
  return [layer(0.25, 0.85), layer(0.7, 0.55), layer(1.6, 0.30)].join(' ');
}

/** The same glow for text (text-shadow). */
export function glowText(c: RGBA, radius = 8): string {
  const layer = (k: number, a: number) => `0 0 ${(radius * k * 2).toFixed(2)}px ${css(c, a)}`;
  return [layer(0.25, 0.85), layer(0.7, 0.55), layer(1.6, 0.30)].join(', ');
}

export type Weight = 'regular' | 'medium' | 'semibold' | 'bold';
const WEIGHTS: Record<Weight, number> = { regular: 400, medium: 500, semibold: 600, bold: 700 };

/** Holo.mono(size, weight): the monospaced system font (SF Mono → JetBrains Mono). */
export function mono(size: number, weight: Weight = 'medium'): React.CSSProperties {
  return { fontFamily: 'var(--font-mono)', fontSize: size, fontWeight: WEIGHTS[weight] };
}

/** Holo.display(size, weight) and `.system(design: .rounded)` (SF Rounded → Nunito). */
export function rounded(size: number, weight: Weight = 'regular'): React.CSSProperties {
  return { fontFamily: 'var(--font-rounded)', fontSize: size, fontWeight: WEIGHTS[weight] };
}

/** Seconds since 2001-01-01, as `Date.timeIntervalSinceReferenceDate` (the animations' clock). */
export function referenceTime(): number { return Date.now() / 1000 - 978_307_200; }
