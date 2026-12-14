// The text + voice chat hologram (Hologram/ChatHologram.swift): conversation, live transcript,
// confirmation bar, input status line, attachment chips and the two-row input bar.
import { useEffect, useLayoutEffect, useRef, useState, type CSSProperties } from 'react';
import type { AttachmentChip, ChatMessage } from '../../shared/types';
import { act, useKyora, useKyoraShallow } from '../store';
import { HoloIconToggle, HoloPanel, HUDLabel } from './Holo';
import { Holo, css, glowFilter, mono, opacity, rounded, type RGBA } from './holoTheme';
import { Icon } from './icons';
import { KeyboardRouter, useKeyboard } from '../keyboard/KeyboardRouter';

// MARK: Messages

function MessageBubble({ message }: { message: ChatMessage }) {
  const user = message.role === 'user';
  const tint = user ? Holo.amber : Holo.cyan;
  return (
    <div style={{ display: 'flex', alignItems: 'flex-start', gap: 8, justifyContent: user ? 'flex-end' : 'flex-start', opacity: message.restored ? 0.6 : 1 }}>
      {user && <div style={{ minWidth: 40, flex: 'none' }} />}
      <div style={{ display: 'flex', flexDirection: 'column', alignItems: user ? 'flex-end' : 'flex-start', gap: 3, minWidth: 0 }}>
        <HUDLabel text={`${user ? 'YOU' : 'KYORA'} · ${message.language}`} color={tint} size={8} />
        <div className="selectable" style={{
          ...rounded(14), color: 'rgba(255,255,255,0.95)', padding: '8px 11px', borderRadius: 10, lineHeight: 1.25,
          background: css(tint, 0.10), boxShadow: `inset 0 0 0 1px ${css(tint, 0.35)}`, whiteSpace: 'pre-wrap', overflowWrap: 'anywhere',
        }}>
          {message.text === '' && message.isStreaming ? '…' : message.text}
        </div>
        {message.attachmentNames.length > 0 && (
          <div style={{ display: 'flex', gap: 4, flexWrap: 'nowrap', maxWidth: '100%', overflow: 'hidden' }}>
            {message.attachmentNames.slice(0, 6).map((name) => (
              <span key={name} style={{ display: 'flex', alignItems: 'center', gap: 3, ...mono(9), color: css(Holo.amber), padding: '3px 6px', borderRadius: 99, background: css(Holo.amber, 0.12), whiteSpace: 'nowrap', overflow: 'hidden', textOverflow: 'ellipsis' }}>
                <Icon name="paperclip" size={9} />{name}
              </span>
            ))}
          </div>
        )}
        {message.link && (
          <a href={message.link.url} onClick={(e) => { e.preventDefault(); act('openLink', message.link!.url); }} style={{
            display: 'flex', alignItems: 'center', gap: 5, ...mono(11, 'bold'), color: css(Holo.deep), background: css(Holo.cyan),
            padding: '6px 10px', borderRadius: 99, textDecoration: 'none',
          }}>
            <Icon name="arrow.up.forward.app" size={11} weight="bold" />{message.link.title}
          </a>
        )}
      </div>
      {!user && <div style={{ minWidth: 40, flex: 'none' }} />}
    </div>
  );
}

function MessageList() {
  const messages = useKyora((s) => s.messages);
  const shown = messages.slice(-40);
  const scroller = useRef<HTMLDivElement>(null);
  const lastText = messages[messages.length - 1]?.text;
  const lastId = messages[messages.length - 1]?.id;
  useLayoutEffect(() => {
    const el = scroller.current;
    if (el) el.scrollTo({ top: el.scrollHeight, behavior: 'smooth' });
  }, [lastText, lastId]);
  // When the list gives way to the turn cards (or gets room back), the newest message stays in view.
  useEffect(() => {
    const el = scroller.current;
    if (!el) return;
    const o = new ResizeObserver(() => { el.scrollTop = el.scrollHeight; });
    o.observe(el);
    return () => o.disconnect();
  }, []);
  return (
    <div ref={scroller} className="holo-scroll" style={{ maxHeight: 220, overflowY: 'auto', overflowX: 'hidden', flex: '0 1 auto', minHeight: 0 }}>
      <div style={{ display: 'flex', flexDirection: 'column', gap: 8, padding: '4px 0' }}>
        {shown.map((m) => <MessageBubble key={m.id} message={m} />)}
      </div>
    </div>
  );
}

/** The words being recognised right now. */
function PartialTranscriptRow() {
  const text = useKyora((s) => s.partialTranscript);
  if (!text) return null;
  return (
    <div style={{ display: 'flex', alignItems: 'center', gap: 6, color: css(Holo.cyan) }}>
      <Icon name="waveform" size={13} />
      <span style={{ ...mono(12), color: css(Holo.ice, 0.8), display: '-webkit-box', WebkitLineClamp: 2, WebkitBoxOrient: 'vertical', overflow: 'hidden' }}>{text}</span>
    </div>
  );
}

// MARK: Status line

interface Status { icon: string; text: string; color: RGBA; fixSettings?: boolean }

/** Why heard speech was set aside, in a few words. */
export function ignoredReason(code: string, ko: boolean): string {
  switch (code) {
    case 'echo': return ko ? '제 목소리' : 'my own voice';
    case 'while speaking': return ko ? '제가 말하는 중' : 'while I spoke';
    case 'speech tail': return ko ? '제 말 끝부분' : 'end of my sentence';
    case 'typing': return ko ? '입력 중' : 'you were typing';
    case 'duplicate': return ko ? '반복' : 'repeated';
    case 'unclear': return ko ? '불분명' : 'unclear';
    case 'music': return ko ? '음악 재생 중' : 'music playing';
    case 'filler': return ko ? '추임새' : 'filler';
    case 'someone else': return ko ? '다른 분께 하신 말' : 'for someone else';
    default: return code;
  }
}

function useInputStatus(): Status {
  const s = useKyoraShallow((x) => ({
    currentLanguage: x.currentLanguage, busy: x.busy, pushToTalkActive: x.pushToTalkActive, micMuted: x.micMuted, voiceState: x.voiceState,
    composing: x.composing, phase: x.phase, recentlyIgnored: x.recentlyIgnored, lastHeard: x.lastHeard,
  }));
  const ko = s.currentLanguage === 'ko';
  if (s.busy) return { icon: 'hourglass', text: ko ? '요청을 처리하고 있습니다…' : 'Working on it…', color: Holo.amber };
  if (s.pushToTalkActive) return { icon: 'mic.fill', text: ko ? '듣고 있습니다 — 말씀이 끝나면 버튼에서 손을 떼십시오' : "Listening — let go when you're done", color: Holo.green };
  if (s.micMuted) return { icon: 'mic.slash', text: ko ? '마이크가 꺼져 있습니다 — MIC 또는 말하기 버튼을 한 번 누르면 켜집니다' : 'Microphone off — tap MIC or TALK once to turn it on', color: opacity(Holo.ice, 0.6) };
  switch (s.voiceState.kind) {
    case 'denied': return { icon: 'exclamationmark.triangle.fill', text: ko ? '마이크·음성 인식 권한이 꺼져 있습니다' : 'Microphone or speech permission is off', color: Holo.red, fixSettings: true };
    case 'failed': return { icon: 'exclamationmark.triangle.fill', text: (ko ? '음성 인식 문제: ' : 'Voice problem: ') + s.voiceState.message, color: Holo.red };
    case 'unavailable': return { icon: 'exclamationmark.triangle.fill', text: ko ? s.voiceState.ko : s.voiceState.en, color: Holo.amber };
    case 'starting': return { icon: 'mic', text: ko ? '마이크를 켜는 중…' : 'Starting the microphone…', color: opacity(Holo.ice, 0.7) };
    case 'off': return { icon: 'mic', text: ko ? '듣기를 켜는 중입니다 — 바로 켜려면 말하기 버튼을 한 번 누르십시오' : 'Turning listening on — tap TALK once to start now', color: opacity(Holo.ice, 0.7) };
    case 'listening': break;
  }
  if (s.composing) return { icon: 'keyboard', text: ko ? '입력 중 — "쿄라"로 부르는 말만 음성으로 받습니다' : 'Typing — speech only counts when it starts with "Kyora"', color: opacity(Holo.ice, 0.6) };
  if (s.phase === 'asleep') return { icon: 'moon.zzz', text: ko ? '대기 중 — "Wake up Kyora" 또는 "쿄라, …"라고 말씀하십시오' : 'Asleep — say "Wake up Kyora" or "Kyora, …"', color: opacity(Holo.ice, 0.6) };
  if (s.recentlyIgnored) {
    const why = ignoredReason(s.recentlyIgnored.reason, ko);
    return { icon: 'ear', text: (ko ? '무시한 말 (' + why + '): ' : 'Ignored (' + why + '): ') + s.recentlyIgnored.text, color: opacity(Holo.amber, 0.85) };
  }
  if (s.lastHeard) return { icon: 'ear', text: (ko ? '들은 말: ' : 'Heard: ') + s.lastHeard, color: opacity(Holo.cyan, 0.8) };
  return { icon: 'waveform', text: ko ? '듣고 있습니다 — 그냥 말씀하시면 됩니다' : 'Listening — just talk', color: opacity(Holo.cyan, 0.8) };
}

function InputStatusLine() {
  const st = useInputStatus();
  const ko = useKyora((s) => s.currentLanguage === 'ko');
  const someoneElse = useKyora((s) => s.recentlyIgnored?.reason === 'someone else');
  const link: CSSProperties = { ...mono(11, 'bold'), color: css(Holo.cyan), background: 'none', border: 0, padding: 0, cursor: 'pointer', whiteSpace: 'nowrap' };
  return (
    <div style={{ display: 'flex', alignItems: 'center', gap: 6, color: css(st.color), padding: '0 4px' }}>
      <div data-input-status onClick={() => act('openInputCheck')} style={{ display: 'flex', alignItems: 'center', gap: 6, flex: 1, minWidth: 0, cursor: 'pointer' }}>
        <Icon name={st.icon} size={11} />
        <span style={{ ...mono(11), whiteSpace: 'nowrap', overflow: 'hidden', textOverflow: 'ellipsis', lineHeight: 1.2 }}>{st.text}</span>
        <div style={{ flex: 1, minWidth: 4 }} />
        <Icon name="stethoscope" size={11} style={{ opacity: 0.7 }} />
      </div>
      {st.fixSettings && <button style={link} onClick={() => act('openPrivacySettings', 'microphone')}>{ko ? '설정 열기' : 'Open Settings'}</button>}
      {someoneElse && <button style={link} onClick={() => act('claimIgnoredSpeech')}>{ko ? '제게 하신 말' : 'That was for you'}</button>}
    </div>
  );
}

// MARK: Confirmation and attachments

function ConfirmationBar() {
  const ko = useKyora((s) => s.currentLanguage === 'ko');
  const button = (filled: boolean, tint: RGBA): CSSProperties => ({
    ...rounded(15, 'semibold'), padding: '7px 14px', borderRadius: 8, cursor: 'pointer', border: 0,
    color: filled ? css(Holo.deep) : css(tint), background: filled ? css(tint) : css(tint, 0.18),
  });
  return (
    <div style={{ display: 'flex', alignItems: 'center', gap: 10, padding: '0 4px' }}>
      <Icon name="questionmark.circle.fill" size={15} style={{ color: css(Holo.amber) }} />
      <span style={{ ...mono(12), color: css(Holo.ice, 0.9) }}>{ko ? '진행할까요?' : 'Proceed?'}</span>
      <div style={{ flex: 1 }} />
      <button style={button(true, Holo.cyan)} onClick={() => act('answerConfirmation', true)}>{ko ? '네' : 'Yes'}</button>
      <button style={button(false, Holo.red)} onClick={() => act('answerConfirmation', false)}>{ko ? '아니요' : 'No'}</button>
    </div>
  );
}

function AttachmentChips() {
  const items = useKyora((s) => s.attachments);
  return (
    <div className="holo-scroll" style={{ display: 'flex', gap: 6, overflowX: 'auto' }}>
      {items.map((a: AttachmentChip) => {
        const tint = a.state === 'failed' ? Holo.red : a.state === 'reading' ? Holo.ice : Holo.amber;
        return (
          <span key={a.id} title={a.note} style={{ display: 'flex', alignItems: 'center', gap: 5, ...mono(10), color: css(tint), padding: '4px 8px', borderRadius: 99, background: css(tint, 0.12), boxShadow: `inset 0 0 0 1px ${css(tint, 0.35)}`, whiteSpace: 'nowrap' }}>
            <Icon name="paperclip" size={10} />{a.name}
            <button aria-label="remove" onClick={() => act('removeAttachment', a.id)} style={{ background: 'none', border: 0, color: 'inherit', cursor: 'pointer', padding: 0 }}>
              <Icon name="xmark" size={9} weight="bold" />
            </button>
          </span>
        );
      })}
    </div>
  );
}

// MARK: Input bar

/** ⌨︎: Kyora's own keyboard on or off for the chat (the original's keyboardButton). */
function KeyboardButton() {
  const ko = useKyora((s) => s.currentLanguage === 'ko');
  const k = useKeyboard();
  const on = k.visible && k.targetID === 'chat';
  return (
    <button aria-label={ko ? '쿄라 키보드' : 'Kyora keyboard'} onMouseDown={(e) => e.preventDefault()} onClick={() => KeyboardRouter.toggle('chat')} style={{
      width: 34, height: 42, flex: 'none', background: 'none', border: 0, padding: 0, cursor: 'pointer', display: 'grid', placeItems: 'center',
      color: on ? css(Holo.cyan) : css(Holo.ice, 0.75),
    }}><Icon name={on ? 'keyboard.fill' : 'keyboard'} size={17} /></button>
  );
}

/** TALK: one tap and Kyora listens; held, push-to-talk (listens while held, acts on release). */
function TalkButton() {
  const s = useKyoraShallow((x) => ({ ptt: x.pushToTalkActive, listening: x.voiceState.kind === 'listening', awake: x.phase !== 'asleep', muted: x.micMuted, ko: x.currentLanguage === 'ko' }));
  const live = s.ptt || (s.listening && s.awake && !s.muted);
  const tint = live ? Holo.green : Holo.cyan;
  const icon = s.ptt ? 'mic.circle.fill' : live ? 'waveform.circle.fill' : 'mic.circle';
  const label = live ? (s.ko ? '듣는 중' : 'LIVE') : (s.ko ? '말하기' : 'TALK');
  const pressed = useRef<{ holding: boolean; timer: number } | null>(null);
  const down = () => {
    if (pressed.current) return;
    const p = { holding: false, timer: 0 };
    p.timer = window.setTimeout(() => { p.holding = true; act('pushToTalk', true); }, 400);
    pressed.current = p;
  };
  const up = () => {
    const p = pressed.current;
    if (!p) return;
    window.clearTimeout(p.timer);
    if (p.holding) act('pushToTalk', false); else act('listenNow');
    pressed.current = null;
  };
  return (
    <div role="button" data-talk aria-label={s.ko ? '누르면 듣기 시작 · 길게 누르면 누르는 동안 듣기' : 'Tap to listen · hold to talk while held'}
      onPointerDown={(e) => { (e.target as Element).setPointerCapture?.(e.pointerId); down(); }} onPointerUp={up} onPointerCancel={up}
      style={{
        width: 52, height: 44, borderRadius: 10, flex: 'none', display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center', gap: 2,
        color: css(tint), background: css(tint, live ? 0.22 : 0.08), boxShadow: `inset 0 0 0 1px ${css(tint, 0.5)}`, cursor: 'pointer', userSelect: 'none', touchAction: 'none',
      }}>
      <Icon name={icon} size={24} />
      <span style={{ ...mono(8, 'bold'), lineHeight: 1.1 }}>{label}</span>
    </div>
  );
}

function PlusMenu({ onPasteText }: { onPasteText: (text: string) => void }) {
  const ko = useKyora((s) => s.currentLanguage === 'ko');
  const cameraOn = useKyora((s) => s.visionOn);
  const sharing = useKyora((s) => s.screenSharing);
  const hasFiles = useKyora((s) => s.attachments.length > 0);
  const [open, setOpen] = useState(false);
  const file = useRef<HTMLInputElement>(null);
  const media = useRef<HTMLInputElement>(null);
  const pick = (input: HTMLInputElement | null) => {
    if (!input?.files?.length) return;
    const paths = [...input.files].map((f) => window.kyora.pathForFile(f)).filter(Boolean);
    input.value = '';
    if (paths.length) act('attach', paths);
  };
  const item = (icon: string, label: string, run: () => void) => (
    <button className="holo-menu-item" onClick={() => { setOpen(false); run(); }}>
      <span>{label}</span><Icon name={icon} size={14} />
    </button>
  );
  const tint = cameraOn || sharing || hasFiles ? Holo.green : Holo.cyan;
  return (
    <div style={{ position: 'relative', flex: 'none' }}>
      <button aria-label={ko ? '첨부와 비전' : 'Attachments and vision'} onClick={() => setOpen((o) => !o)} style={{
        width: 44, height: 42, borderRadius: 9, display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center', gap: 2,
        color: css(tint), background: 'rgba(255,255,255,0.03)', boxShadow: `inset 0 0 0 1px ${css(Holo.cyan, 0.3)}`, border: 0, cursor: 'pointer',
      }}>
        <Icon name="plus.circle.fill" size={19} />
        <span style={{ ...mono(7, 'bold'), lineHeight: 1.1 }}>{ko ? '첨부' : 'ADD'}</span>
      </button>
      {open && (
        <>
          <div style={{ position: 'fixed', inset: 0, zIndex: 50 }} onClick={() => setOpen(false)} />
          <div className="holo-menu" style={{ position: 'absolute', bottom: 50, left: 0, zIndex: 51 }}>
            {item('doc.badge.plus', ko ? '파일 첨부' : 'Attach files', () => file.current?.click())}
            {item('photo.on.rectangle', ko ? '사진·동영상 첨부' : 'Attach photos or videos', () => media.current?.click())}
            {item('doc.on.clipboard', ko ? '붙여넣기' : 'Paste', () => {
              void act('pasteClipboard').then((r) => { const t = (r as { text?: string } | undefined)?.text; if (t) onPasteText(t); });
            })}
            {item('camera', ko ? '카메라 화면 첨부' : 'Attach what the camera sees', () => act('attachCameraPhoto'))}
            <div className="holo-menu-divider" />
            {item(cameraOn ? 'eye.slash' : 'eye', cameraOn ? (ko ? '카메라 끄기' : 'Turn the camera off') : (ko ? '실시간 카메라 비전' : 'Live camera vision'),
              () => act('submit', cameraOn ? (ko ? '카메라 꺼' : 'turn off the camera') : (ko ? '카메라 켜' : 'turn on the camera'), 'button'))}
            {item(sharing ? 'rectangle.slash' : 'rectangle.on.rectangle', sharing ? (ko ? '화면 공유 중지' : 'Stop screen sharing') : (ko ? '화면 공유' : 'Share screen'),
              () => act('submit', sharing ? (ko ? '화면 공유 중지' : 'stop sharing') : (ko ? '화면 공유해줘' : 'share my screen'), 'button'))}
          </div>
        </>
      )}
      <input ref={file} type="file" multiple hidden onChange={(e) => pick(e.currentTarget)} />
      <input ref={media} type="file" multiple hidden accept="image/*,video/*" onChange={(e) => pick(e.currentTarget)} />
    </div>
  );
}

function InputField({ draft, setDraft, send }: { draft: string; setDraft: (s: string | ((d: string) => string)) => void; send: (s: string) => void }) {
  const ko = useKyora((s) => s.currentLanguage === 'ko');
  const wallpaper = useKyora((s) => s.desktopMode === 'wallpaper');
  const [focused, setFocused] = useState(false);
  const [overlay, setOverlay] = useState(false);
  const box = useRef<HTMLDivElement>(null);
  const placeholder = ko ? '쿄라에게 말하거나 입력하십시오…' : 'Speak or type to Kyora…';
  const keyboard = useKeyboard();
  const ownKeyboard = keyboard.visible && keyboard.targetID === 'chat';
  // Typing (the HUD makes room): the field has the focus, or Kyora's keyboard types into it.
  useEffect(() => { if (!wallpaper || ownKeyboard) act('setTyping', focused || ownKeyboard); }, [focused, wallpaper, ownKeyboard]);
  // Every change of the text, also the ones the field does not type itself (sending empties it,
  // Kyora's keyboard, a paste, the overlay handing its text back), as SwiftUI's onChange(of: draft):
  // text in the field means typing, and while it lasts speech only counts when it names Kyora.
  const typed = useRef<boolean | null>(null);
  useEffect(() => {
    const hasText = draft.trim() !== '';
    if (typed.current === null) { typed.current = hasText; if (!hasText) return; }
    typed.current = hasText;
    act('noteTyping', hasText);
  }, [draft]);
  // What Kyora's own keyboard types into, and what its send key does.
  const current = useRef(draft);
  current.current = draft;
  const actions = useRef({ setDraft, send });
  actions.current = { setDraft, send };
  // Registered once (a re-render must not take the keyboard away from the field).
  useEffect(() => {
    KeyboardRouter.register('chat', {
      get: () => current.current,
      set: (t) => { current.current = t; actions.current.setDraft(t); },
      submit: (t) => actions.current.send(t),
    });
    return () => KeyboardRouter.register('chat', null);
  }, []);
  // The overlay over the field: while it is open it draws the text; when it closes the draft comes back.
  useEffect(() => window.kyora.onOverlayState((st) => {
    if ((st.field ?? 'chat') !== 'chat') return;
    setOverlay(st.open);
    if (!st.open) setDraft(st.draft);
  }), [setDraft]);
  // The overlay follows the field wherever the layout moves it.
  useEffect(() => {
    const el = box.current;
    if (!el) return;
    const report = () => {
      const r = el.getBoundingClientRect();
      window.kyora.reportInputRect({ x: r.x, y: r.y, width: r.width, height: r.height });
    };
    const o = new ResizeObserver(report);
    o.observe(el);
    o.observe(document.body);
    report();
    const t = window.setInterval(report, 1000);
    return () => { o.disconnect(); window.clearInterval(t); };
  }, []);
  // On the desktop the HUD cannot take the keyboard: the input overlay opens over the field (unless
  // the Kyora keyboard was chosen for every field: then it comes up instead).
  const openOverlay = () => {
    void KeyboardRouter.refreshMode().then(() => {
      if (KeyboardRouter.focus('chat')) return;
      const r = box.current?.getBoundingClientRect();
      if (r) window.kyora.requestInput({ x: r.x, y: r.y, width: r.width, height: r.height, draft: current.current });
    });
  };
  const lit = focused || overlay;
  return (
    <div ref={box} data-input-field onPointerDown={wallpaper ? openOverlay : undefined} style={{
      flex: 1, minWidth: 96, padding: '9px 12px', borderRadius: 10, background: 'rgba(0,0,0,0.35)',
      boxShadow: `inset 0 0 0 1px ${css(Holo.cyan, lit ? 0.8 : 0.3)}`, display: 'flex', alignItems: 'center',
    }}>
      <input
        value={overlay ? '' : draft}
        placeholder={overlay ? '' : placeholder}
        readOnly={wallpaper}
        tabIndex={wallpaper ? -1 : 0}
        onFocus={() => { setFocused(true); void KeyboardRouter.refreshMode().then(() => KeyboardRouter.focus('chat')); }}
        onBlur={() => setFocused(false)}
        onChange={(e) => setDraft(e.target.value)}
        onKeyDown={(e) => { if (e.key === 'Enter' && !e.nativeEvent.isComposing) { e.preventDefault(); send(e.currentTarget.value); } }}
        style={{ width: '100%', height: 22, ...rounded(15), color: '#fff', background: 'transparent', border: 0, outline: 'none', caretColor: css(Holo.cyan), cursor: wallpaper ? 'text' : undefined }}
      />
    </div>
  );
}

export function ChatHologram({ compact = false }: { compact?: boolean }) {
  const s = useKyoraShallow((x) => ({
    ko: x.currentLanguage === 'ko', typing: x.typing, confirm: x.pendingConfirmation !== null, files: x.attachments.length,
    micMuted: x.micMuted, voiceMuted: x.voiceMuted, spaceOpen: x.spaceOpen, panel: x.activePanel,
  }));
  const [draft, setDraft] = useState('');
  const [dropping, setDropping] = useState(false);
  const send = (typed: string) => {
    const text = typed.trim();
    if (!text && s.files === 0) return;
    setDraft('');
    act('submit', text);
  };
  const blank = draft.trim() === '' && s.files === 0;
  const empty = draft === '' && s.files === 0;
  return (
    <HoloPanel style={{ padding: 12, flex: '0 1 auto', minHeight: 0, display: 'flex', flexDirection: 'column' }} bodyStyle={{ display: 'flex', flexDirection: 'column', minHeight: 0, flex: '0 1 auto' }}>
      <div
        onDragOver={(e) => { e.preventDefault(); setDropping(true); }}
        onDragLeave={() => setDropping(false)}
        onDrop={(e) => {
          e.preventDefault();
          setDropping(false);
          const paths = [...e.dataTransfer.files].map((f) => window.kyora.pathForFile(f)).filter(Boolean);
          if (paths.length) act('attach', paths);
        }}
        style={{ display: 'flex', flexDirection: 'column', gap: 8, minHeight: 0, flex: '0 1 auto' }}>
        {!compact && <MessageList />}
        <PartialTranscriptRow />
        {s.confirm && <ConfirmationBar />}
        <InputStatusLine />
        {s.files > 0 && <AttachmentChips />}
        <div style={{ display: 'flex', flexDirection: 'column', gap: 8, flexShrink: 0 }}>
          <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
            <PlusMenu onPasteText={(t) => setDraft((d) => d + t)} />
            <InputField draft={draft} setDraft={setDraft} send={send} />
            <KeyboardButton />
            <button aria-label="send" disabled={blank} onClick={() => send(draft)} style={{
              background: 'none', border: 0, padding: 0, cursor: blank ? 'default' : 'pointer', flex: 'none',
              color: empty ? css(Holo.ice, 0.3) : css(Holo.cyan), filter: empty ? undefined : glowFilter(Holo.cyan, 6),
            }}>
              <Icon name="arrow.up.circle.fill" size={30} />
            </button>
            <TalkButton />
          </div>
          {!s.typing && (
            <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
              <HoloIconToggle icon={s.micMuted ? 'mic.slash.fill' : 'mic.fill'} active={!s.micMuted} tint={s.micMuted ? Holo.red : Holo.cyan}
                label={s.micMuted ? 'MIC OFF' : 'MIC'} onClick={() => act('setMicMuted', !s.micMuted)} />
              <HoloIconToggle icon={s.voiceMuted ? 'speaker.slash.fill' : 'speaker.wave.2.fill'} active={!s.voiceMuted} tint={s.voiceMuted ? Holo.red : Holo.cyan}
                label={s.voiceMuted ? 'AI MUTED' : 'VOICE'} onClick={() => act('setVoiceMuted', !s.voiceMuted)} />
              <div style={{ flex: 1 }} />
              <HoloIconToggle icon="cube.transparent" active={s.spaceOpen} tint={Holo.amber} label="3D" onClick={() => act('setSpaceOpen', !s.spaceOpen)} />
              <HoloIconToggle icon="hammer.fill" active={s.panel === 'studio'} tint={Holo.green} label="STUDIO" onClick={() => act('showPanel', s.panel === 'studio' ? null : 'studio')} />
              <HoloIconToggle icon="film" active={s.panel === 'video'} tint={Holo.cyan} label="VIDEO" onClick={() => act('showPanel', s.panel === 'video' ? null : 'video')} />
            </div>
          )}
        </div>
      </div>
      {dropping && <div style={{ position: 'absolute', inset: 0, borderRadius: 14, boxShadow: `inset 0 0 0 2px ${css(Holo.green, 0.9)}`, pointerEvents: 'none' }} />}
    </HoloPanel>
  );
}
