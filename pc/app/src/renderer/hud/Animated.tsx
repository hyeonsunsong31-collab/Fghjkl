// The animated pieces of the HUD (ArcCore.swift, HoloTheme.swift, PresenceManager.swift): each is a
// canvas on its own timeline that reads the live phase and level itself, so only it redraws.
import { useCallback, useRef } from 'react';
import type { AssistantPhase } from '../../shared/types';
import { live, useKyora } from '../store';
import { HoloCanvas } from './HoloCanvas';
import { drawArcCore, drawHexBackdrop, drawPresence, drawScanlines, drawWaveform } from './drawings';
import { Holo, css, glowFilter, phaseColor } from './holoTheme';

/** The core at a fixed phase and level (onboarding). 30 fps. */
export function ArcCore({ phase, level, size, paused = false }: { phase: AssistantPhase; level: number; size: number; paused?: boolean }) {
  const draw = useCallback((ctx: CanvasRenderingContext2D, w: number, h: number, t: number) => drawArcCore(ctx, w, h, { phase, level, time: t }), [phase, level]);
  return (
    <HoloCanvas draw={draw} fps={30} paused={paused} width={size} height={size}
      style={{ filter: glowFilter(phaseColor(phase), 14), overflow: 'visible' }} />
  );
}

/** The core reading the live phase and microphone level (0.6 while speaking). */
export function LiveArcCore({ size, onTap, onLongPress }: { size: number; onTap?: () => void; onLongPress?: () => void }) {
  const phase = useKyora((s) => s.phase);
  const paused = useKyora((s) => s.hudPaused);
  const draw = useCallback((ctx: CanvasRenderingContext2D, w: number, h: number, t: number) => {
    const s = live();
    drawArcCore(ctx, w, h, { phase: s.phase, level: s.phase === 'speaking' ? 0.6 : s.inputLevel, time: t });
  }, []);
  const press = useLongPress(onTap, onLongPress, 800);
  return (
    <div data-kyora-core aria-label={`Kyora core, ${phase}`} {...press} style={{ width: size, height: size, cursor: 'pointer', flex: 'none' }}>
      <HoloCanvas draw={draw} fps={30} paused={paused} width={size} height={size} style={{ filter: glowFilter(phaseColor(phase), 14) }} />
    </div>
  );
}

/** The live audio-level waveform (32 bars, 20 fps). */
export function LiveWaveform({ width = 220, height = 28 }: { width?: number; height?: number }) {
  const phase = useKyora((s) => s.phase);
  const paused = useKyora((s) => s.hudPaused);
  const draw = useCallback((ctx: CanvasRenderingContext2D, w: number, h: number, t: number) => {
    const s = live();
    drawWaveform(ctx, w, h, s.inputLevel, phaseColor(s.phase), t);
  }, []);
  return <HoloCanvas draw={draw} fps={20} paused={paused} width={width} height={height} style={{ filter: glowFilter(phaseColor(phase), 5) }} />;
}

/** The animated hexagonal field behind everything (12 fps). */
export function HexBackdrop() {
  const paused = useKyora((s) => s.hudPaused);
  const draw = useCallback((ctx: CanvasRenderingContext2D, w: number, h: number, t: number) => drawHexBackdrop(ctx, w, h, t % 100_000), []);
  return <HoloCanvas draw={draw} fps={12} paused={paused} style={{ position: 'absolute', inset: 0 }} />;
}

/** Scanlines with a slow sweep, added on top (plus-lighter, 15 fps). */
export function Scanlines() {
  const paused = useKyora((s) => s.hudPaused);
  return <HoloCanvas draw={drawScanlines} fps={15} paused={paused} style={{ position: 'absolute', inset: 0, mixBlendMode: 'plus-lighter', pointerEvents: 'none' }} />;
}

/** The presence hologram: a 480×270 frame five times a second, fitted into the tile. */
export function PresenceTile({ width = 160, height = 90 }: { width?: number; height?: number }) {
  const draw = useCallback((ctx: CanvasRenderingContext2D, w: number, h: number, t: number) => {
    const s = live();
    // resizeAspect: the 16:9 frame fills the 16:9 tile.
    const k = Math.min(w / 480, h / 270);
    ctx.translate((w - 480 * k) / 2, (h - 270 * k) / 2);
    ctx.scale(k, k);
    drawPresence(ctx, { phase: s.phase, micMuted: s.micMuted, isAwake: s.phase !== 'asleep', inputLevel: s.inputLevel, time: Math.floor(t * 5) * 0.2 });
  }, []);
  return (
    <div style={{ width, height, borderRadius: 10, overflow: 'hidden', position: 'relative', flex: 'none' }}>
      <HoloCanvas draw={draw} fps={5} width={width} height={height} />
      <div style={{ position: 'absolute', inset: 0, borderRadius: 10, boxShadow: `inset 0 0 0 1px ${css(Holo.cyan, 0.45)}`, pointerEvents: 'none' }} />
    </div>
  );
}

/** Tap, or hold for `ms` (SwiftUI's onTapGesture + onLongPressGesture). */
export function useLongPress(onTap?: () => void, onLongPress?: () => void, ms = 800) {
  const timer = useRef<number | undefined>(undefined);
  const long = useRef(true);
  const handlers = useRef({ onTap, onLongPress });
  handlers.current = { onTap, onLongPress };
  return {
    onPointerDown: () => {
      long.current = false;
      window.clearTimeout(timer.current);
      timer.current = window.setTimeout(() => { long.current = true; handlers.current.onLongPress?.(); }, ms);
    },
    onPointerUp: () => {
      window.clearTimeout(timer.current);
      if (!long.current) handlers.current.onTap?.();
      long.current = true;
    },
    onPointerLeave: () => { window.clearTimeout(timer.current); long.current = true; },
  };
}
