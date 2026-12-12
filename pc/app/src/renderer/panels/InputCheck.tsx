// The input check (Hologram/InputCheckView.swift), opened from the status line under the chat: a
// typing test in a second field, the Kyora keyboard's mode, what the microphone, the recogniser and
// the text field are doing right now (refreshed every second), what the start-up guard switched off,
// the actions, and the latest input events. Drawn as the iPad's form sheet: a grouped list under a
// title bar with Close.
import { useCallback, useEffect, useState, type ReactNode } from 'react';
import { createPortal } from 'react-dom';
import type { InputCheckInfo, InputCheckRequest } from '../../shared/ipc';
import { HoloPanel } from '../hud/Holo';
import { Holo, css } from '../hud/holoTheme';
import { Icon } from '../hud/icons';
import { act, useKyora } from '../store';
import { HudTextField, SegmentedPicker, TextButton } from './common';
import { KeyboardRouter, useKeyboard } from '../keyboard/KeyboardRouter';
import { KyoraKeyboard } from '../keyboard/KyoraKeyboard';

const sans = (size: number, weight = 400) => ({ fontFamily: 'var(--font-sans)', fontSize: size, fontWeight: weight });
const secondary = 'rgba(235,235,245,0.6)';

/** A section of an inset grouped list: a small header, rounded rows, an optional footer. */
function Section({ header, footer, children }: { header: string; footer?: string; children: ReactNode }) {
  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
      <span style={{ ...sans(13), color: secondary, textTransform: 'uppercase', letterSpacing: 0.3, padding: '0 14px' }}>{header}</span>
      <div style={{ display: 'flex', flexDirection: 'column', borderRadius: 10, background: 'rgba(44,44,46,0.92)', overflow: 'hidden' }}>{children}</div>
      {footer && <span style={{ ...sans(13), color: secondary, padding: '0 14px', lineHeight: 1.35 }}>{footer}</span>}
    </div>
  );
}

function Row({ children, first }: { children: ReactNode; first?: boolean }) {
  return <div style={{ padding: '10px 14px', borderTop: first ? undefined : '0.5px solid rgba(84,84,88,0.6)' }}>{children}</div>;
}

function ActionRow({ icon, label, onClick, disabled, first }: { icon: string; label: string; onClick: () => void; disabled?: boolean; first?: boolean }) {
  return (
    <Row first={first}>
      <button className="holo-button" disabled={disabled} onClick={onClick} style={{
        display: 'flex', alignItems: 'center', gap: 10, background: 'none', border: 0, padding: 0, width: '100%', textAlign: 'left',
        ...sans(17), color: css(Holo.cyan, disabled ? 0.35 : 1), cursor: disabled ? 'default' : 'pointer',
      }}>
        <Icon name={icon} size={17} weight="regular" />{label}
      </button>
    </Row>
  );
}

export function InputCheck() {
  const ko = useKyora((s) => s.currentLanguage === 'ko');
  const [info, setInfo] = useState<InputCheckInfo | null>(null);
  const [test, setTest] = useState('');
  const [reenabled, setReenabled] = useState<string[]>([]);
  const ask = useCallback((r: InputCheckRequest) => window.kyora.inputCheck(r).then(setInfo), []);
  // TimelineView(.periodic(by: 1)): the status refreshes every second while the sheet is open.
  useEffect(() => {
    void ask({ kind: 'get' });
    const t = window.setInterval(() => void ask({ kind: 'get' }), 1000);
    return () => window.clearInterval(t);
  }, [ask]);
  const close = () => void act('closeInputCheck');
  useEffect(() => {
    const key = (e: KeyboardEvent) => { if (e.key === 'Escape') { e.preventDefault(); close(); } };
    window.addEventListener('keydown', key);
    return () => window.removeEventListener('keydown', key);
  }, []); // eslint-disable-line react-hooks/exhaustive-deps

  const send = (text = test) => {
    if (!text.trim()) return;
    setTest('');
    void ask({ kind: 'send', text });
  };
  useKeyboard();
  const startup = info?.startup;
  const showStartup = !!startup && (startup.disabled.length > 0 || !!startup.previousFailure);

  return createPortal(
    <div onClick={close} style={{ position: 'fixed', inset: 0, background: 'rgba(0,0,0,0.45)', display: 'flex', alignItems: 'center', justifyContent: 'center', zIndex: 40 }}>
      <HoloPanel corner={14} style={{ width: 620, maxWidth: '94vw', height: '86vh', padding: 0, display: 'flex', flexDirection: 'column' }}
        bodyStyle={{ display: 'flex', flexDirection: 'column', minHeight: 0, flex: 1 }}>
        <div data-keeps-escape onClick={(e) => e.stopPropagation()} style={{ display: 'flex', flexDirection: 'column', minHeight: 0, flex: 1, background: 'rgba(0,0,0,0.55)', borderRadius: 14 }}>
          <div style={{ display: 'flex', alignItems: 'center', padding: '14px 16px 10px', borderBottom: '0.5px solid rgba(84,84,88,0.6)' }}>
            <div style={{ width: 60 }} />
            <span style={{ ...sans(17, 600), color: '#fff', flex: 1, textAlign: 'center' }}>{ko ? '입력 점검' : 'Input check'}</span>
            <div style={{ width: 60, display: 'flex', justifyContent: 'flex-end' }}><TextButton label={ko ? '닫기' : 'Close'} onClick={close} /></div>
          </div>
          <div className="holo-scroll" style={{ overflowY: 'auto', padding: '16px 18px 24px', display: 'flex', flexDirection: 'column', gap: 24 }}>
            <Section header={ko ? '입력 시험' : 'Typing test'} footer={ko
              ? '여기서 보낸 말도 대화창에 그대로 전달됩니다. 바탕화면에 있는 동안에는 입력칸을 누르면 그 위에 입력 창이 열립니다(어디서든 Ctrl+Alt+K). \'항상\'을 고르면 늘 쿄라 키보드를 씁니다.'
              : 'What you send here goes to the conversation like anything typed in the chat. While I am on the desktop, clicking a field opens a typing window over it (or Ctrl+Alt+K anywhere). "Always" uses the Kyora keyboard every time.'}>
              <Row first>
                <HudTextField id="input-check" value={test} onChange={setTest} onSubmit={(t) => send(t)} placeholder={ko ? '여기에 입력해 보십시오' : 'Type here to test'} />
              </Row>
              <Row>
                <div style={{ display: 'flex', alignItems: 'center', gap: 12 }}>
                  <span style={{ ...sans(17), color: '#fff', whiteSpace: 'nowrap' }}>{ko ? '쿄라 키보드' : 'Kyora keyboard'}</span>
                  <div style={{ flex: 1 }}>
                    <SegmentedPicker value={info?.keyboardMode ?? 'auto'} onChange={(mode) => void ask({ kind: 'keyboard', mode })} options={[
                      { value: 'auto', label: ko ? '자동' : 'Automatic' }, { value: 'always', label: ko ? '항상' : 'Always' }, { value: 'off', label: ko ? '끄기' : 'Off' },
                    ]} />
                  </div>
                </div>
              </Row>
              <ActionRow icon="arrow.up.circle.fill" label={ko ? '쿄라에게 보내기' : 'Send to Kyora'} disabled={!test.trim()} onClick={() => send()} />
            </Section>

            <Section header={ko ? '지금 상태' : 'Right now'}>
              <Row first>
                <div style={{ display: 'flex', flexDirection: 'column', gap: 6, fontFamily: 'var(--font-mono)', fontSize: 13, color: '#fff' }}>
                  <span>{info?.build ?? ''}</span>
                  {(info?.rows ?? []).map((r) => (
                    <div key={r.key} style={{ display: 'flex', alignItems: 'flex-start', gap: 8 }}>
                      <span style={{ color: secondary, whiteSpace: 'nowrap' }}>{ko ? r.ko : r.en}</span>
                      <div style={{ flex: 1, minWidth: 8 }} />
                      <span className="selectable" style={{ textAlign: 'right', wordBreak: 'break-word' }}>{r.value}</span>
                    </div>
                  ))}
                </div>
              </Row>
            </Section>

            {showStartup && startup && (
              <Section header={ko ? '안전 시작' : 'Safe start'} footer={ko
                ? '시작하다가 앱이 꺼진 기능은 다음 실행에서 자동으로 꺼집니다. 새 버전에서는 다시 시도합니다.'
                : 'A feature that ended the app while starting is switched off at the next launch; a new build tries it again.'}>
                {startup.previousFailure && (
                  <Row first>
                    <div style={{ display: 'flex', gap: 8, fontFamily: 'var(--font-mono)', fontSize: 13 }}>
                      <span style={{ color: secondary }}>{ko ? '지난 실행이 끝난 단계' : 'Previous launch ended in'}</span>
                      <div style={{ flex: 1 }} />
                      <span style={{ color: '#fff' }}>{startup.previousFailure}</span>
                    </div>
                  </Row>
                )}
                {startup.disabled.map((name, i) => (
                  <ActionRow key={name} first={!startup.previousFailure && i === 0} icon="power"
                    label={(reenabled.includes(name) ? (ko ? '다시 켰습니다: ' : 'Switched back on: ') : (ko ? '다시 켜기: ' : 'Switch back on: ')) + name}
                    onClick={() => { setReenabled((r) => [...r, name]); void ask({ kind: 'enable', step: name }); }} />
                ))}
              </Section>
            )}

            <Section header={ko ? '조치' : 'Actions'} footer={ko ? '기록 파일: 문서 › Kyora › Logs › input.txt' : 'Log file: Documents › Kyora › Logs › input.txt'}>
              <ActionRow first icon="arrow.clockwise" label={ko ? '듣기 다시 시작' : 'Restart listening'} onClick={() => void ask({ kind: 'listen' })} />
              <ActionRow icon="arrow.left.arrow.right" label={ko ? '다른 음성 인식기로 바꾸기' : 'Switch to the other recogniser'} onClick={() => void ask({ kind: 'switchRecogniser' })} />
              <ActionRow icon="doc.on.doc" label={info?.copied ? (ko ? '복사했습니다' : 'Copied') : (ko ? '점검 결과 복사' : 'Copy the report')} onClick={() => void ask({ kind: 'copy' })} />
              <ActionRow icon="gearshape" label={ko ? 'Windows 설정 열기 (마이크 권한)' : 'Open Windows Settings (microphone)'} onClick={() => void ask({ kind: 'privacy' })} />
            </Section>

            <Section header={ko ? '최근 입력 기록' : 'Latest input events'}>
              {(info?.events ?? []).map((e, i) => (
                <Row key={`${e.stamp}-${i}`} first={i === 0}>
                  <div className="selectable" style={{ display: 'flex', gap: 8, fontFamily: 'var(--font-mono)', fontSize: 12, alignItems: 'flex-start' }}>
                    <span style={{ color: secondary, whiteSpace: 'nowrap' }}>{e.stamp}</span>
                    <span style={{ color: '#fff', wordBreak: 'break-word' }}>{e.text}</span>
                  </div>
                </Row>
              ))}
            </Section>
          </div>
          {/* The HUD's keyboard is behind this sheet: the sheet shows its own for its field. */}
          {KeyboardRouter.visibleInSheet('input-check') && <div style={{ padding: 6 }}><KyoraKeyboard width={600} /></div>}
        </div>
      </HoloPanel>
    </div>,
    document.body,
  );
}
