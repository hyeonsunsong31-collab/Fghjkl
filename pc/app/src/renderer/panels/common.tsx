// What the side panels share (Hologram/Panels.swift and the SwiftUI controls they use): the panel
// container with its title and close button, the segmented picker, the rounded text field, and plain
// text buttons. The text field takes the keyboard through the input overlay while the HUD sits on
// the desktop (where it cannot have the keys), exactly like the chat's field.
import { useEffect, useRef, useState, type CSSProperties, type ReactNode } from 'react';
import type { FieldLook } from '../../shared/ipc';
import { HoloPanel, HUDLabel } from '../hud/Holo';
import { Holo, css, glowFilter, mono, type RGBA, type Weight } from '../hud/holoTheme';
import { Icon } from '../hud/icons';
import { act, useKyora } from '../store';

/** `PanelContainer(title:icon:close:)`: icon and HUD label, the close button (Esc), then the content. */
export function PanelContainer({ title, icon, close, children, style }: {
  title: string; icon: string; close?: () => void; children: ReactNode; style?: CSSProperties;
}) {
  const shut = close ?? (() => act('showPanel', null));
  // Esc closes the panel while the HUD has the keyboard (in front, or in a window).
  const shutRef = useRef(shut);
  shutRef.current = shut;
  useEffect(() => {
    const key = (e: KeyboardEvent) => {
      if (e.key !== 'Escape' || e.defaultPrevented) return;
      const target = e.target as HTMLElement | null;
      if (target?.closest?.('[data-keeps-escape]')) return;
      e.preventDefault();
      shutRef.current();
    };
    window.addEventListener('keydown', key);
    return () => window.removeEventListener('keydown', key);
  }, []);
  return (
    <HoloPanel style={{ padding: 14, display: 'flex', flexDirection: 'column', flex: 1, minHeight: 0, maxHeight: '100%', ...style }}
      bodyStyle={{ display: 'flex', flexDirection: 'column', gap: 10, minHeight: 0, flex: 1 }}>
      <div style={{ display: 'flex', alignItems: 'center', gap: 8, flexShrink: 0 }}>
        <span style={{ color: css(Holo.cyan), filter: glowFilter(Holo.cyan, 5) }}><Icon name={icon} size={17} weight="regular" /></span>
        <HUDLabel text={title} color={Holo.cyan} size={12} />
        <div style={{ flex: 1 }} />
        <button className="holo-button" aria-label="close" onClick={shut} style={{
          width: 30, height: 30, borderRadius: 15, display: 'flex', alignItems: 'center', justifyContent: 'center',
          background: 'rgba(255,255,255,0.06)', color: css(Holo.ice), border: 0, padding: 0, cursor: 'pointer',
        }}><Icon name="xmark" size={14} weight="bold" /></button>
      </div>
      {children}
    </HoloPanel>
  );
}

/** `Picker(...).pickerStyle(.segmented)` in dark mode. */
export function SegmentedPicker<T extends string | number>({ options, value, onChange }: {
  options: { value: T; label: string }[]; value: T; onChange: (v: T) => void;
}) {
  return (
    <div role="tablist" style={{
      display: 'flex', padding: 2, borderRadius: 9, background: 'rgba(118,118,128,0.24)', flexShrink: 0, gap: 0,
    }}>
      {options.map((o) => {
        const on = o.value === value;
        return (
          <button key={String(o.value)} role="tab" aria-selected={on} onClick={() => onChange(o.value)} style={{
            flex: 1, height: 28, border: 0, borderRadius: 7, cursor: 'pointer', padding: '0 8px',
            background: on ? 'rgba(99,99,102,1)' : 'transparent', color: '#fff',
            boxShadow: on ? '0 3px 8px rgba(0,0,0,0.12), 0 3px 1px rgba(0,0,0,0.04)' : undefined,
            fontFamily: 'var(--font-sans)', fontSize: 13, fontWeight: on ? 600 : 500, whiteSpace: 'nowrap',
          }}>{o.label}</button>
        );
      })}
    </div>
  );
}

/** How `.textFieldStyle(.roundedBorder)` draws its text: the system font at body size. */
export const ROUNDED_BORDER: FieldLook = { fontSize: 15, padX: 8, padY: 6 };

/**
 * A text field (`TextField(...).textFieldStyle(.roundedBorder)`). On the desktop a click opens the
 * input overlay over it; the overlay's typing comes back here, and Return calls `onSubmit`.
 */
export function HudTextField({ id, value, onChange, onSubmit, placeholder, look = ROUNDED_BORDER, mono: monospaced = false, style }: {
  id: string; value: string; onChange: (text: string) => void; onSubmit?: (text: string) => void; placeholder: string;
  look?: FieldLook; mono?: boolean; style?: CSSProperties;
}) {
  const wallpaper = useKyora((s) => s.desktopMode === 'wallpaper');
  const [overlay, setOverlay] = useState(false);
  const box = useRef<HTMLDivElement>(null);
  const change = useRef(onChange);
  const submit = useRef(onSubmit);
  change.current = onChange;
  submit.current = onSubmit;
  const fieldLook: FieldLook = { ...look, mono: monospaced };

  useEffect(() => window.kyora.onOverlayState((st) => {
    if (st.field !== id) return;
    setOverlay(st.open);
    if (!st.open) change.current(st.draft);
  }), [id]);
  useEffect(() => window.kyora.onFieldInput((ev) => {
    if (ev.field !== id) return;
    change.current(ev.text);
    if (ev.kind === 'send') submit.current?.(ev.text);
  }), [id]);
  // While the overlay is open it follows the field (the panel may move as it lays out).
  useEffect(() => {
    if (!overlay) return;
    const el = box.current;
    if (!el) return;
    const report = () => {
      const r = el.getBoundingClientRect();
      window.kyora.reportInputRect({ x: r.x, y: r.y, width: r.width, height: r.height, field: id });
    };
    const o = new ResizeObserver(report);
    o.observe(el);
    o.observe(document.body);
    const t = window.setInterval(report, 500);
    return () => { o.disconnect(); window.clearInterval(t); };
  }, [overlay, id]);

  const openOverlay = () => {
    const r = box.current?.getBoundingClientRect();
    if (r) window.kyora.requestInput({ x: r.x, y: r.y, width: r.width, height: r.height, draft: value, field: id, placeholder, look: fieldLook });
  };
  const font: CSSProperties = monospaced ? { fontFamily: 'var(--font-mono)' } : { fontFamily: 'var(--font-sans)' };
  return (
    <div ref={box} data-field={id} onPointerDown={wallpaper ? openOverlay : undefined} style={{
      display: 'flex', alignItems: 'center', padding: `${look.padY}px ${look.padX}px`, borderRadius: 6,
      background: 'rgba(28,28,30,1)', boxShadow: `inset 0 0 0 0.5px ${overlay ? css(Holo.cyan, 0.8) : 'rgba(84,84,88,0.65)'}`,
      cursor: 'text', minWidth: 0, ...style,
    }}>
      <input
        value={overlay ? '' : value}
        placeholder={overlay ? '' : placeholder}
        readOnly={wallpaper}
        tabIndex={wallpaper ? -1 : 0}
        spellCheck={false}
        onChange={(e) => onChange(e.target.value)}
        onKeyDown={(e) => {
          if (e.key === 'Enter' && !e.nativeEvent.isComposing) { e.preventDefault(); onSubmit?.(e.currentTarget.value); }
        }}
        style={{
          width: '100%', height: Math.round(look.fontSize * 1.45), ...font, fontSize: look.fontSize, color: '#fff',
          background: 'transparent', border: 0, outline: 'none', caretColor: css(Holo.cyan), padding: 0, minWidth: 0,
        }}
      />
    </div>
  );
}

/** A plain text button in the HUD's monospaced font (`Button(title).font(Holo.mono(…)).foregroundStyle(…)`). */
export function MonoButton({ label, onClick, color = Holo.cyan, size = 11, weight = 'bold', icon, disabled }: {
  label: string; onClick: () => void; color?: RGBA; size?: number; weight?: Weight; icon?: string; disabled?: boolean;
}) {
  return (
    <button className="holo-button" onClick={onClick} disabled={disabled} style={{
      ...mono(size, weight), color: css(color, disabled ? 0.4 : 1), background: 'none', border: 0, padding: 0,
      cursor: disabled ? 'default' : 'pointer', display: 'inline-flex', alignItems: 'center', gap: 4, whiteSpace: 'nowrap',
    }}>
      {icon && <Icon name={icon} size={size} />}
      {label}
    </button>
  );
}

/** `RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.03))` behind a row. */
export const rowStyle: CSSProperties = { padding: 8, borderRadius: 8, background: 'rgba(255,255,255,0.03)' };
