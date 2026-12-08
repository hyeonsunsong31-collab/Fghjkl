// A canvas redrawn on a timeline, as SwiftUI's TimelineView(.animation(minimumInterval:paused:)):
// at most `fps` frames a second, nothing while paused (the last frame stays), sharp at any pixel
// density. Without a fixed size it fills its parent.
import { useEffect, useRef, type CSSProperties } from 'react';
import { referenceTime } from './holoTheme';

export type DrawFn = (ctx: CanvasRenderingContext2D, width: number, height: number, time: number) => void;

interface Props {
  draw: DrawFn;
  fps: number;
  paused?: boolean;
  width?: number;
  height?: number;
  style?: CSSProperties;
  className?: string;
}

export function HoloCanvas({ draw, fps, paused = false, width, height, style, className }: Props) {
  const ref = useRef<HTMLCanvasElement>(null);
  // The latest drawing function (it reads live values), without restarting the loop.
  const drawRef = useRef(draw);
  drawRef.current = draw;
  const size = useRef({ w: width ?? 0, h: height ?? 0 });

  useEffect(() => {
    const canvas = ref.current!;
    const ctx = canvas.getContext('2d', { alpha: true })!;
    const render = () => {
      const { w, h } = size.current;
      if (w <= 0 || h <= 0) return;
      const dpr = window.devicePixelRatio || 1;
      const pw = Math.round(w * dpr), ph = Math.round(h * dpr);
      if (canvas.width !== pw || canvas.height !== ph) { canvas.width = pw; canvas.height = ph; }
      ctx.setTransform(1, 0, 0, 1, 0, 0);
      ctx.clearRect(0, 0, pw, ph);
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
      drawRef.current(ctx, w, h, referenceTime());
    };
    let observer: ResizeObserver | undefined;
    if (width === undefined || height === undefined) {
      observer = new ResizeObserver((entries) => {
        const r = entries[0].contentRect;
        size.current = { w: width ?? r.width, h: height ?? r.height };
        render();
      });
      observer.observe(canvas);
    } else {
      size.current = { w: width, h: height };
    }
    render();
    let frame = 0;
    let last = 0;
    const interval = 1000 / fps;
    const loop = (now: number) => {
      frame = requestAnimationFrame(loop);
      if (now - last < interval - 2) return;
      last = now;
      render();
    };
    if (!paused) frame = requestAnimationFrame(loop);
    return () => { cancelAnimationFrame(frame); observer?.disconnect(); };
  }, [fps, paused, width, height]);

  return (
    <canvas
      ref={ref}
      className={className}
      style={{ display: 'block', width: width ?? '100%', height: height ?? '100%', ...style }}
    />
  );
}
