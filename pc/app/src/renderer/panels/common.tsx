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
import { KeyboardRouter } from '../keyboard/KeyboardRouter';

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
  const text = useRef(value);
  change.current = onChange;
  submit.current = onSubmit;
  text.current = value;
  const fieldLook: FieldLook = { ...look, mono: monospaced };
  // The Kyora keyboard can type here too.
  useEffect(() => {
    KeyboardRouter.register(id, {
      get: () => text.current,
      set: (t) => { text.current = t; change.current(t); },
      submit: (t) => submit.current?.(t),
    });
    return () => KeyboardRouter.register(id, null);
  }, [id]);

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
    void KeyboardRouter.refreshMode().then(() => {
      if (KeyboardRouter.focus(id)) return;
      const r = box.current?.getBoundingClientRect();
      if (r) window.kyora.requestInput({ x: r.x, y: r.y, width: r.width, height: r.height, draft: text.current, field: id, placeholder, look: fieldLook });
    });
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
        onFocus={() => { if (!wallpaper) void KeyboardRouter.refreshMode().then(() => KeyboardRouter.focus(id)); }}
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

/** `Toggle(label, isOn:)`: the label, then an iOS switch (51×31) in the tint when on. */
export function HoloToggle({ label, on, onChange, tint = Holo.cyan, size = 17 }: {
  label: string; on: boolean; onChange: (on: boolean) => void; tint?: RGBA; size?: number;
}) {
  return (
    <label style={{ display: 'flex', alignItems: 'center', gap: 12, cursor: 'pointer', minHeight: 31 }}>
      <span style={{ flex: 1, fontFamily: 'var(--font-sans)', fontSize: size, color: '#fff', lineHeight: 1.25 }}>{label}</span>
      <button role="switch" aria-checked={on} aria-label={label} onClick={() => onChange(!on)} style={{
        position: 'relative', width: 51, height: 31, flex: 'none', borderRadius: 16, border: 0, padding: 0, cursor: 'pointer',
        background: on ? css(tint) : 'rgba(120,120,128,0.32)', transition: 'background .2s',
      }}>
        <span style={{
          position: 'absolute', top: 2, left: on ? 22 : 2, width: 27, height: 27, borderRadius: 14, background: '#fff',
          boxShadow: '0 3px 8px rgba(0,0,0,0.15), 0 3px 1px rgba(0,0,0,0.06)', transition: 'left .2s',
        }} />
      </button>
    </label>
  );
}

/** `Slider(value:in:step:)`: a 4 pt track filled in the tint and a white 28 pt knob. */
export function HoloSlider({ value, min, max, step = 1, onChange, onCommit, tint = Holo.cyan, label }: {
  value: number; min: number; max: number; step?: number; onChange: (v: number) => void; onCommit?: (v: number) => void; tint?: RGBA; label?: string;
}) {
  const f = (value - min) / (max - min || 1);
  return (
    <input type="range" className="holo-slider" aria-label={label} min={min} max={max} step={step} value={value}
      onChange={(e) => onChange(Number(e.target.value))}
      onPointerUp={(e) => onCommit?.(Number((e.target as HTMLInputElement).value))}
      onKeyUp={(e) => onCommit?.(Number((e.target as HTMLInputElement).value))}
      style={{ flex: 1, minWidth: 80, ['--fill' as string]: `${(f * 100).toFixed(2)}%`, ['--tint' as string]: css(tint) }} />
  );
}

/** `ProgressView(value:)` tinted: a thin rounded bar. */
export function HoloProgress({ value, tint = Holo.cyan }: { value: number; tint?: RGBA }) {
  return (
    <div style={{ height: 4, borderRadius: 2, background: 'rgba(120,120,128,0.32)', overflow: 'hidden' }}>
      <div style={{ width: `${Math.max(0, Math.min(1, value)) * 100}%`, height: '100%', background: css(tint), borderRadius: 2, transition: 'width .25s' }} />
    </div>
  );
}

/** `.buttonStyle(.borderedProminent)` (filled in the tint) or `.bordered` (a light wash of it). */
export function FilledButton({ label, onClick, tint = Holo.cyan, prominent = true, style }: {
  label: string; onClick: () => void; tint?: RGBA; prominent?: boolean; style?: CSSProperties;
}) {
  return (
    <button className="holo-button" onClick={onClick} style={{
      alignSelf: 'flex-start', padding: '7px 14px', borderRadius: 8, border: 0, cursor: 'pointer',
      fontFamily: 'var(--font-sans)', fontSize: 15, fontWeight: 600,
      background: prominent ? css(tint) : css(tint, 0.15), color: prominent ? '#fff' : css(tint), ...style,
    }}>{label}</button>
  );
}

/** A plain `Button` in the app's tint (cyan text at body size). */
export function TextButton({ label, onClick, tint = Holo.cyan, size = 17 }: { label: string; onClick: () => void; tint?: RGBA; size?: number }) {
  return (
    <button className="holo-button" onClick={onClick} style={{
      alignSelf: 'flex-start', background: 'none', border: 0, padding: 0, cursor: 'pointer', textAlign: 'left',
      fontFamily: 'var(--font-sans)', fontSize: size, color: css(tint),
    }}>{label}</button>
  );
}
