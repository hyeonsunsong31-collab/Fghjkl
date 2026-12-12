// The input overlay: a transparent, always-on-top window laid exactly over one of the HUD's text fields
// while the HUD sits on the desktop (where it cannot take the keyboard). It draws the text, the caret
// and the placeholder; the HUD under it draws the field. In the chat's field Return sends and the
// overlay stays open for the next message, as the iPad's keyboard did; in a panel's field (a search,
// an address) Return submits and closes it. Esc or clicking elsewhere closes it.
import { useEffect, useRef, useState } from 'react';
import type { FieldLook, OverlayOpen } from '../../shared/ipc';
import { Holo, css, mono, rounded } from '../hud/holoTheme';

const CHAT_LOOK: FieldLook = { fontSize: 15, padX: 12, padY: 9 };

export function InputOverlay() {
  const [draft, setDraft] = useState('');
  const [open, setOpen] = useState<OverlayOpen>({ draft: '', korean: false, field: 'chat' });
  const field = useRef<HTMLInputElement>(null);
  const which = useRef('chat');

  useEffect(() => window.kyora.overlay.onOpen((s) => {
    which.current = s.field ?? 'chat';
    setOpen(s);
    setDraft(s.draft);
    requestAnimationFrame(() => {
      field.current?.focus();
      const n = s.draft.length;
      field.current?.setSelectionRange(n, n);
    });
  }), []);

  useEffect(() => {
    const blur = () => window.kyora.overlay.send({ kind: 'close', text: field.current?.value ?? '', field: which.current });
    window.addEventListener('blur', blur);
    return () => window.removeEventListener('blur', blur);
  }, []);

  const chat = (open.field ?? 'chat') === 'chat';
  const look = open.look ?? CHAT_LOOK;
  const placeholder = open.placeholder ?? (open.korean ? '쿄라에게 말하거나 입력하십시오…' : 'Speak or type to Kyora…');
  const font = look.mono ? mono(look.fontSize) : rounded(look.fontSize);
  return (
    <div style={{ position: 'fixed', inset: 0, display: 'flex', alignItems: 'center', padding: `${look.padY}px ${look.padX}px`, background: 'transparent' }}>
      <input
        ref={field}
        value={draft}
        autoFocus
        placeholder={placeholder}
        onChange={(e) => { setDraft(e.target.value); window.kyora.overlay.send({ kind: 'change', text: e.target.value, field: which.current }); }}
        onKeyDown={(e) => {
          if (e.nativeEvent.isComposing) return;
          if (e.key === 'Enter') {
            e.preventDefault();
            const text = e.currentTarget.value;
            if (chat) {
              if (!text.trim()) return;
              setDraft('');
            }
            window.kyora.overlay.send({ kind: 'send', text, field: which.current });
          } else if (e.key === 'Escape') {
            e.preventDefault();
            window.kyora.overlay.send({ kind: 'close', text: e.currentTarget.value, field: which.current });
          }
        }}
        style={{ width: '100%', height: Math.round(look.fontSize * 1.45), ...font, color: '#fff', background: 'transparent', border: 0, outline: 'none', caretColor: css(Holo.cyan) }}
      />
    </div>
  );
}
