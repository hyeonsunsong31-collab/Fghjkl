// The input overlay: a transparent, always-on-top window laid exactly over the HUD's text field while
// the HUD sits on the desktop (where it cannot take the keyboard). It draws the text, the caret and
// the placeholder; the HUD under it draws the field. Return sends (and stays open for the next
// message, as the iPad's keyboard did); Esc or clicking elsewhere closes it.
import { useEffect, useRef, useState } from 'react';
import { Holo, css, rounded } from '../hud/holoTheme';

export function InputOverlay() {
  const [draft, setDraft] = useState('');
  const [korean, setKorean] = useState(false);
  const field = useRef<HTMLInputElement>(null);

  useEffect(() => window.kyora.overlay.onOpen((s) => {
    setDraft(s.draft);
    setKorean(s.korean);
    requestAnimationFrame(() => {
      field.current?.focus();
      const n = s.draft.length;
      field.current?.setSelectionRange(n, n);
    });
  }), []);

  useEffect(() => {
    const blur = () => window.kyora.overlay.send({ kind: 'close', text: field.current?.value ?? '' });
    window.addEventListener('blur', blur);
    return () => window.removeEventListener('blur', blur);
  }, []);

  return (
    <div style={{ position: 'fixed', inset: 0, display: 'flex', alignItems: 'center', padding: '9px 12px', background: 'transparent' }}>
      <input
        ref={field}
        value={draft}
        autoFocus
        placeholder={korean ? '쿄라에게 말하거나 입력하십시오…' : 'Speak or type to Kyora…'}
        onChange={(e) => { setDraft(e.target.value); window.kyora.overlay.send({ kind: 'change', text: e.target.value }); }}
        onKeyDown={(e) => {
          if (e.nativeEvent.isComposing) return;
          if (e.key === 'Enter') {
            e.preventDefault();
            const text = e.currentTarget.value;
            if (!text.trim()) return;
            setDraft('');
            window.kyora.overlay.send({ kind: 'send', text });
          } else if (e.key === 'Escape') {
            e.preventDefault();
            window.kyora.overlay.send({ kind: 'close', text: e.currentTarget.value });
          }
        }}
        style={{ width: '100%', height: 22, ...rounded(15), color: '#fff', background: 'transparent', border: 0, outline: 'none', caretColor: css(Holo.cyan) }}
      />
    </div>
  );
}
