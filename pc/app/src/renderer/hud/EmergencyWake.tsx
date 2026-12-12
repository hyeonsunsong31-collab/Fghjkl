// The emergency wake button (Hologram/EmergencyWakeOverlay.swift): an amber-to-red disc with a white
// rim and a ring that pulses outwards every 1.6 s. Asleep it shows "power", awake the waveform.
import { act, useKyora } from '../store';
import { Holo, css, glowFilter } from './holoTheme';
import { Icon } from './icons';

export function EmergencyWakeButton() {
  const awake = useKyora((s) => s.phase !== 'asleep');
  return (
    <button aria-label="Emergency wake · 비상 웨이크" onClick={() => act('emergencyWake')} style={{
      width: 64, height: 64, background: 'none', border: 0, padding: 0, cursor: 'pointer', display: 'grid', placeItems: 'center',
    }}>
      <div style={{ width: 58, height: 58, position: 'relative', borderRadius: '50%', filter: glowFilter(Holo.amber, 10) }}>
        <div style={{ position: 'absolute', inset: 0, borderRadius: '50%', background: `radial-gradient(circle 30px at 50% 50%, ${css(Holo.amber, 0.95)} 2px, ${css(Holo.red, 0.75)} 30px)` }} />
        <div style={{ position: 'absolute', inset: 0, borderRadius: '50%', boxShadow: 'inset 0 0 0 2px rgba(255,255,255,0.85)' }} />
        <div className="wake-pulse" style={{ position: 'absolute', inset: 0, borderRadius: '50%', boxShadow: `inset 0 0 0 2px ${css(Holo.amber)}` }} />
        <div style={{ position: 'absolute', inset: 0, display: 'grid', placeItems: 'center', color: '#fff' }}>
          <Icon name={awake ? 'waveform.circle.fill' : 'power'} size={22} weight="bold" />
        </div>
      </div>
    </button>
  );
}

/** Bottom right, above the chat's input rows; out of the way while typing. While the HUD sits in the
 *  desktop the button floats over every app in a window of its own, at this very place (FloatingWindows),
 *  so the HUD leaves it to that one. */
export function EmergencyWakeLayer({ bottom }: { bottom: number }) {
  const typing = useKyora((s) => s.typing);
  const floating = useKyora((s) => s.desktopMode === 'wallpaper' || s.desktopMode === 'bottom' || s.desktopMode === 'focus');
  if (typing || floating) return null;
  return (
    <div style={{ position: 'absolute', right: 14, bottom, zIndex: 6 }}>
      <EmergencyWakeButton />
    </div>
  );
}
