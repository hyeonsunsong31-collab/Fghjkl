// HoloTheme's view pieces: the hologram panel (material, panel fill, tint gradient, 1 px border and
// the outer corner brackets), the HUD label, and the icon toggle.
import type { CSSProperties, ReactNode } from 'react';
import { Holo, css, glowFilter, mono, opacity, type RGBA } from './holoTheme';
import { Icon } from './icons';

/** Four corner brackets drawn 3 pt outside the panel (`CornerBrackets(length:)`.padding(-3)). */
export function CornerBrackets({ tint = Holo.cyan, length = 14, width = 2, inset = -3 }: { tint?: RGBA; length?: number; width?: number; inset?: number }) {
  const half = width / 2;
  const box = length + width;
  const corner = (rotate: number, pos: CSSProperties) => (
    <svg width={box} height={box} viewBox={`${-half} ${-half} ${box} ${box}`}
      style={{ position: 'absolute', overflow: 'visible', transform: `rotate(${rotate}deg)`, ...pos }} aria-hidden>
      <path d={`M0 ${length}V0H${length}`} fill="none" stroke={css(tint)} strokeWidth={width} strokeLinecap="round" strokeLinejoin="miter" />
    </svg>
  );
  const o = inset - half;
  return (
    <div style={{ position: 'absolute', inset: 0, pointerEvents: 'none' }}>
      {corner(0, { left: o, top: o })}
      {corner(90, { right: o, top: o })}
      {corner(180, { right: o, bottom: o })}
      {corner(270, { left: o, bottom: o })}
    </div>
  );
}

interface PanelProps {
  corner?: number;
  tint?: RGBA;
  style?: CSSProperties;
  className?: string;
  children?: ReactNode;
  onClick?: () => void;
  /** Style of the content wrapper (for content that must shrink with the panel). */
  bodyStyle?: CSSProperties;
}

/** `.holoPanel(corner:tint:)`. */
export function HoloPanel({ corner = 14, tint = Holo.cyan, style, className, children, onClick, bodyStyle }: PanelProps) {
  return (
    <div className={`holo-panel ${className ?? ''}`} onClick={onClick} style={{ position: 'relative', borderRadius: corner, ...style }}>
      <div className="holo-panel-material" style={{ borderRadius: corner }} />
      <div style={{
        position: 'absolute', inset: 0, borderRadius: corner, pointerEvents: 'none',
        background: `linear-gradient(to bottom right, ${css(tint, 0.12)}, transparent 50%, ${css(tint, 0.05)}), ${css(Holo.panel)}`,
      }} />
      <div style={{ position: 'relative', ...bodyStyle }}>{children}</div>
      <div style={{ position: 'absolute', inset: 0, borderRadius: corner, border: `1px solid ${css(tint, 0.45)}`, pointerEvents: 'none' }} />
      <CornerBrackets tint={tint} />
    </div>
  );
}

/** Small uppercase monospaced label (`HUDLabel`). */
export function HUDLabel({ text, color = Holo.ice, size = 10, style }: { text: string; color?: RGBA; size?: number; style?: CSSProperties }) {
  return (
    <span style={{ ...mono(size, 'semibold'), letterSpacing: 1.2, color: css(color, 0.85), textTransform: 'uppercase', whiteSpace: 'nowrap', lineHeight: 1.2, ...style }}>
      {text.toUpperCase()}
    </span>
  );
}

/** `HoloIconToggle`: icon over a tiny label, 50×42, tinted when active. */
export function HoloIconToggle({ icon, active, tint = Holo.cyan, label = '', onClick }: { icon: string; active: boolean; tint?: RGBA; label?: string; onClick: () => void }) {
  const fg = active ? tint : opacity(Holo.ice, 0.7);
  return (
    <button className="holo-button" aria-label={label} onClick={onClick} style={{
      width: 50, height: 42, borderRadius: 9, display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center', gap: 2,
      color: css(fg), background: active ? css(tint, 0.16) : 'rgba(255,255,255,0.03)',
      boxShadow: `inset 0 0 0 1px ${css(tint, active ? 0.85 : 0.3)}`,
      filter: active ? glowFilter(tint, 4) : undefined,
    }}>
      <Icon name={icon} size={17} />
      {label && <span style={{ ...mono(7, 'bold'), lineHeight: 1.1 }}>{label}</span>}
    </button>
  );
}
