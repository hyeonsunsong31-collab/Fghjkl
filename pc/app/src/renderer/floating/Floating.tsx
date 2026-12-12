// The two windows that float over other apps while Kyora sits in the desktop (main: FloatingWindows).
//
// - FloatingOrb: the emergency wake button, the same as the HUD's. Only its disc takes the pointer:
//   over the glow around it clicks pass through to the app below.
// - FloatingTile: the hologram tile of the iPad's picture in picture. Click: microphone on or off
//   (PiP's play/pause). Double click: bring Kyora to the front (PiP's restore). Drag: move it.
//   × (on hover): away until the next wake.
import { useEffect, useRef, useState } from 'react';
import { PresenceTile } from '../hud/Animated';
import { EmergencyWakeButton } from '../hud/EmergencyWake';
import { Holo, css } from '../hud/holoTheme';
import { Icon } from '../hud/icons';
import { act, live } from '../store';

export function FloatingOrb() {
  const inside = useRef(false);
  useEffect(() => {
    const set = (on: boolean) => { if (inside.current !== on) { inside.current = on; window.kyora.float.hit(on); } };
    const move = (e: MouseEvent) => {
      const cx = window.innerWidth / 2, cy = window.innerHeight / 2;
      set(Math.hypot(e.clientX - cx, e.clientY - cy) <= 30);
    };
    const leave = () => set(false);
    window.addEventListener('mousemove', move);
    document.addEventListener('mouseleave', leave);
    return () => { window.removeEventListener('mousemove', move); document.removeEventListener('mouseleave', leave); };
  }, []);
  return (
    <div style={{ position: 'fixed', inset: 0, display: 'grid', placeItems: 'center', background: 'transparent' }}>
      <EmergencyWakeButton />
    </div>
  );
}

export function FloatingTile() {
  const [hover, setHover] = useState(false);
  const drag = useRef<{ x: number; y: number; moved: boolean } | null>(null);
  const lastClick = useRef(0);
  const single = useRef<number | undefined>(undefined);

  const click = () => {
    const now = Date.now();
    if (now - lastClick.current < 320) {
      // A double click: PiP's restore.
      window.clearTimeout(single.current);
      lastClick.current = 0;
      void act('bringToFront');
      return;
    }
    lastClick.current = now;
    window.clearTimeout(single.current);
    single.current = window.setTimeout(() => { void act('setMicMuted', !live().micMuted); }, 320);
  };

  return (
    <div
      onMouseEnter={() => setHover(true)}
      onMouseLeave={() => setHover(false)}
      onPointerDown={(e) => {
        if ((e.target as HTMLElement).closest('[data-close]')) return;
        (e.currentTarget as HTMLElement).setPointerCapture(e.pointerId);
        drag.current = { x: e.screenX, y: e.screenY, moved: false };
      }}
      onPointerMove={(e) => {
        const d = drag.current;
        if (!d) return;
        const dx = e.screenX - d.x, dy = e.screenY - d.y;
        if (!d.moved && Math.hypot(dx, dy) < 4) return;
        if (!d.moved) { d.moved = true; window.kyora.float.drag('start', 0, 0); }
        window.kyora.float.drag('move', dx, dy);
      }}
      onPointerUp={(e) => {
        const d = drag.current;
        drag.current = null;
        if (!d) return;
        if (d.moved) window.kyora.float.drag('end', e.screenX - d.x, e.screenY - d.y);
        else click();
      }}
      style={{ position: 'fixed', inset: 0, cursor: 'pointer', borderRadius: 10, overflow: 'hidden', background: 'transparent' }}>
      <PresenceTile width={window.innerWidth} height={window.innerHeight} />
      {hover && (
        <button data-close aria-label="close" onClick={() => window.kyora.float.close()} style={{
          position: 'absolute', top: 6, right: 6, width: 22, height: 22, borderRadius: 11, border: 0, padding: 0, cursor: 'pointer',
          display: 'grid', placeItems: 'center', background: 'rgba(0,0,0,0.55)', color: css(Holo.ice),
        }}><Icon name="xmark" size={10} weight="bold" /></button>
      )}
    </div>
  );
}
