// The Kyora keyboard (Hologram/JarvisKeyboard.swift JarvisKeyboardView): Korean (two-set, composed into
// syllables), English, numbers and symbols, paste and send, in the original's rows and sizes. Keys act
// on release like buttons and never take the focus from the field; backspace repeats while held.
import { useEffect, useRef, useState, type CSSProperties, type ReactNode } from 'react';
import { Holo, css, mono, rounded } from '../hud/holoTheme';
import { Icon } from '../hud/icons';
import { useKyora } from '../store';
import { KeyboardRouter, useKeyboard } from './KeyboardRouter';

/** Height for a width (keys are a little smaller on a narrow screen). */
export function keyboardHeight(width: number): number {
  const key = width < 520 ? 40 : 48;
  return key * 4 + 6 * 3 + 30 + 16;
}

const keepFocus = (e: React.MouseEvent | React.PointerEvent) => e.preventDefault();

function KeyButton({ height, highlighted = false, tinted = false, onPress, children, style, name }: {
  height: number; highlighted?: boolean; tinted?: boolean; onPress: () => void; children: ReactNode; style?: CSSProperties; name?: string;
}) {
  const [pressed, setPressed] = useState(false);
  const base = tinted ? css(Holo.cyan, 0.9) : `rgba(255,255,255,${highlighted ? 0.28 : 0.1})`;
  return (
    <button data-key={name} onMouseDown={keepFocus}
      onPointerDown={() => setPressed(true)} onPointerLeave={() => setPressed(false)}
      onPointerUp={() => setPressed(false)} onClick={onPress}
      style={{
        flex: 1, minWidth: 0, height, borderRadius: 8, border: 0, padding: 0, cursor: 'pointer',
        display: 'flex', alignItems: 'center', justifyContent: 'center', gap: 4,
        color: tinted ? css(Holo.deep) : '#fff', background: pressed ? css(Holo.cyan, 0.45) : base,
        boxShadow: `inset 0 0 0 1px ${css(Holo.cyan, 0.28)}`, ...style,
      }}>{children}</button>
  );
}

/** Backspace: one press deletes one character; holding it keeps deleting. */
function RepeatKey({ height, onPress, style }: { height: number; onPress: () => void; style?: CSSProperties }) {
  const [active, setActive] = useState(false);
  const timer = useRef<number | undefined>(undefined);
  const fired = useRef(false);
  const stop = (act: boolean) => {
    window.clearTimeout(timer.current);
    window.clearInterval(timer.current);
    if (act && !fired.current) onPress();
    fired.current = false;
    setActive(false);
  };
  useEffect(() => () => { window.clearTimeout(timer.current); window.clearInterval(timer.current); }, []);
  return (
    <button data-key="backspace" aria-label="Delete" onMouseDown={keepFocus}
      onPointerDown={(e) => {
        (e.currentTarget as HTMLElement).setPointerCapture(e.pointerId);
        fired.current = false;
        setActive(true);
        timer.current = window.setTimeout(() => {
          fired.current = true;
          onPress();
          timer.current = window.setInterval(onPress, 80);
        }, 450);
      }}
      onPointerUp={() => stop(true)} onPointerCancel={() => stop(false)}
      style={{
        height, borderRadius: 8, border: 0, padding: 0, cursor: 'pointer', display: 'flex', alignItems: 'center', justifyContent: 'center',
        color: '#fff', background: active ? css(Holo.cyan, 0.45) : 'rgba(255,255,255,0.1)', boxShadow: `inset 0 0 0 1px ${css(Holo.cyan, 0.28)}`, ...style,
      }}><Icon name="delete.left" size={18} /></button>
  );
}

export function KyoraKeyboard({ width }: { width: number }) {
  const ko = useKyora((s) => s.currentLanguage === 'ko');
  const k = useKeyboard();
  const h = width < 520 ? 40 : 48;
  const symbols = k.layout === 'symbols';
  const letterKeys = (index: number) => (k.rows[index] ?? []).map((key, i) => (
    <KeyButton key={`${index}-${i}`} name={key} height={h} onPress={() => KeyboardRouter.press(key)}>
      <span style={rounded(19, 'medium')}>{key}</span>
    </KeyButton>
  ));
  return (
    <div style={{
      width: '100%', height: keyboardHeight(width), padding: 8, borderRadius: 14, display: 'flex', flexDirection: 'column', gap: 6,
      background: 'rgba(5.1,15.3,30.6,0.97)', boxShadow: `inset 0 0 0 1px ${css(Holo.cyan, 0.45)}`,
    }}>
      <div style={{ height: 30, display: 'flex', alignItems: 'center', gap: 10 }}>
        <span style={{ color: css(Holo.cyan) }}><Icon name="keyboard" size={14} /></span>
        <span style={{ ...mono(10, 'bold'), color: css(Holo.cyan), whiteSpace: 'nowrap' }}>{ko ? '쿄라 키보드' : 'KYORA KEYBOARD'}</span>
        <span style={{ ...mono(9), color: css(Holo.ice, 0.55), whiteSpace: 'nowrap', overflow: 'hidden', textOverflow: 'ellipsis', minWidth: 0 }}>
          {ko ? '· 화면 키보드 (입력칸 옆 키보드 버튼으로 켜고 끕니다)' : '· on-screen keyboard (the keyboard button by the text field turns it on and off)'}
        </span>
        <div style={{ flex: 1, minWidth: 4 }} />
        <button aria-label={ko ? '키보드 숨기기' : 'Hide keyboard'} onMouseDown={keepFocus} onClick={() => KeyboardRouter.hide()} style={{
          width: 44, height: 28, background: 'none', border: 0, padding: 0, cursor: 'pointer', color: css(Holo.ice), display: 'grid', placeItems: 'center',
        }}><Icon name="keyboard.chevron.compact.down" size={16} /></button>
      </div>
      <div style={{ display: 'flex', gap: 6 }}>{letterKeys(0)}</div>
      <div style={{ display: 'flex', gap: 6 }}>{letterKeys(1)}</div>
      <div style={{ display: 'flex', gap: 6 }}>
        <KeyButton height={h} highlighted={k.shifted && !symbols} onPress={() => KeyboardRouter.toggleShift()} style={{ flex: 'none', width: h * 1.4 }}>
          {symbols ? <span style={mono(13, 'bold')}>{k.shifted ? '123' : '#+='}</span> : <Icon name={k.shifted ? 'shift.fill' : 'shift'} size={17} />}
        </KeyButton>
        {letterKeys(2)}
        <RepeatKey height={h} onPress={() => KeyboardRouter.backspace()} style={{ flex: 'none', width: h * 1.4 }} />
      </div>
      <div style={{ display: 'flex', gap: 6 }}>
        <KeyButton height={h} onPress={() => KeyboardRouter.toggleSymbols()} style={{ flex: 'none', width: h * 1.5 }}>
          <span style={mono(13, 'bold')}>{symbols ? (ko ? '가A' : 'ABC') : '123'}</span>
        </KeyButton>
        <KeyButton name="language" height={h} onPress={() => KeyboardRouter.toggleLanguage()} style={{ flex: 'none', width: h * 1.5 }}>
          <Icon name="globe" size={14} />
          <span style={{ fontFamily: 'var(--font-sans)', fontSize: 15, fontWeight: 600 }}>{k.layout === 'korean' ? 'A' : '한'}</span>
        </KeyButton>
        <KeyButton name="space" height={h} onPress={() => KeyboardRouter.space()}>
          <span style={mono(13)}>{ko ? '간격' : 'space'}</span>
        </KeyButton>
        <KeyButton height={h} onPress={() => KeyboardRouter.paste()} style={{ flex: 'none', width: h * 1.2 }}>
          <Icon name="doc.on.clipboard" size={16} />
        </KeyButton>
        <KeyButton name="send" height={h} tinted onPress={() => KeyboardRouter.submit()} style={{ flex: 'none', width: h * 2.2 }}>
          <Icon name="return" size={15} weight="bold" />
          <span style={mono(13, 'bold')}>{ko ? '보내기' : 'send'}</span>
        </KeyButton>
      </div>
    </div>
  );
}
