// The onboarding card (Hologram/SettingsPanel.swift, OnboardingPanel): the core, K.Y.O.R.A and three
// steps. On the PC the second step is the first-boot download of the AI engines and voices.
import { useState } from 'react';
import type { DownloadItem } from '../../shared/types';
import { act, useKyora } from '../store';
import { ArcCore } from './Animated';
import { HoloPanel } from './Holo';
import { Holo, css, glowText, mono, rounded } from './holoTheme';

function bytes(n: number, ko: boolean): string {
  if (n >= 1e9) return `${(n / 1e9).toFixed(2)}${ko ? 'GB' : ' GB'}`;
  if (n >= 1e6) return `${(n / 1e6).toFixed(0)}${ko ? 'MB' : ' MB'}`;
  return `${Math.max(0, Math.round(n / 1e3))}${ko ? 'KB' : ' KB'}`;
}

function duration(seconds: number, ko: boolean): string {
  const m = Math.ceil(seconds / 60);
  if (m < 60) return ko ? `약 ${m}분` : `about ${m} min`;
  const h = Math.floor(m / 60), r = m % 60;
  return ko ? `약 ${h}시간 ${r}분` : `about ${h} h ${r} min`;
}

function DownloadRow({ item, ko }: { item: DownloadItem; ko: boolean }) {
  const fraction = item.total > 0 ? Math.min(1, item.received / item.total) : item.state === 'done' ? 1 : 0;
  const tint = item.state === 'failed' ? Holo.red : item.state === 'done' ? Holo.green : Holo.cyan;
  const status = item.state === 'done' ? (ko ? '완료' : 'done')
    : item.state === 'failed' ? (ko ? '실패' : 'failed')
    : item.state === 'verifying' ? (ko ? '확인 중' : 'checking')
    : item.state === 'waiting' ? (ko ? '대기' : 'waiting')
    : item.state === 'skipped' ? (ko ? '건너뜀' : 'skipped')
    : `${Math.floor(fraction * 100)}%`;
  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 3 }}>
      <div style={{ display: 'flex', ...mono(11), color: css(Holo.ice, 0.9), gap: 8 }}>
        <span style={{ flex: 1, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap', textAlign: 'left' }}>{(ko && item.labelKo) || item.label}</span>
        <span style={{ color: css(Holo.ice, 0.6) }}>{item.total > 0 ? bytes(item.total, ko) : ''}</span>
        <span style={{ color: css(tint), minWidth: 52, textAlign: 'right' }}>{status}</span>
      </div>
      <div style={{ height: 3, borderRadius: 2, background: 'rgba(255,255,255,0.1)', overflow: 'hidden' }}>
        <div style={{ width: `${fraction * 100}%`, height: '100%', background: css(tint), transition: 'width .3s' }} />
      </div>
      {item.error && <span style={{ ...mono(10), color: css(Holo.red), textAlign: 'left' }}>{item.error}</span>}
    </div>
  );
}

export function OnboardingPanel() {
  const [step, setStep] = useState(0);
  const ko = useKyora((s) => s.currentLanguage === 'ko') || navigator.language.startsWith('ko');
  const setup = useKyora((s) => s.setup);
  const text = (s: string) => <p style={{ ...rounded(15), color: 'rgba(255,255,255,0.9)', textAlign: 'center', margin: 0, lineHeight: 1.35 }}>{s}</p>;
  // .buttonStyle(.borderedProminent).tint(Holo.cyan): a filled capsule with a white label (iPadOS 26).
  const primary = (label: string, run: () => void) => (
    <button className="holo-lift" onClick={run} style={{
      font: '600 16px var(--font-sans)', color: '#fff', background: css(Holo.cyan), border: 0, borderRadius: 999,
      height: 36, padding: '0 18px', cursor: 'pointer',
    }}>{label}</button>
  );
  const secondary = (label: string, run: () => void) => (
    <button onClick={run} style={{ font: '400 16px var(--font-sans)', color: css(Holo.ice), background: 'none', border: 0, height: 36, padding: '0 12px', cursor: 'pointer' }}>{label}</button>
  );
  const total = setup?.items.reduce((sum, i) => sum + i.total, 0) ?? 0;
  return (
    <HoloPanel corner={20} style={{ padding: 28 }}>
      <div style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', gap: 18 }}>
        <ArcCore phase="listening" level={0.3} size={140} />
        <div style={{ ...rounded(30, 'bold'), color: css(Holo.cyan), textShadow: glowText(Holo.cyan), lineHeight: 1.1 }}>K.Y.O.R.A</div>
        <div style={{ ...mono(12), color: css(Holo.ice, 0.8), textAlign: 'center' }}>
          {ko ? '완전 로컬 에이전틱 AI · 영국 숙녀 집사' : 'Fully on-device agentic AI · your British butler'}
        </div>
        {step === 0 && (
          <>
            {text(ko ? '마이크와 카메라를 허용하면 "Wake up Kyora" 음성 웨이크, 음성 대화, 손동작 3D 조작을 사용할 수 있습니다. Windows 설정 › 개인 정보 및 보안 › 마이크·카메라에서 데스크톱 앱 액세스를 켜 주십시오.'
              : 'Allow the microphone and camera for voice wake, conversation and gesture control: Windows Settings › Privacy & security › Microphone and Camera, with desktop app access on.')}
            {primary(ko ? '권한 허용' : 'Grant permissions', () => { void act('checkPermissions'); setStep(1); })}
          </>
        )}
        {step === 1 && (
          <>
            {text(ko ? `AI 엔진과 음성 모델${total ? `(약 ${bytes(total, true)})` : ''}을 한 번만 내려받으면 이후 완전 오프라인으로 동작합니다. 내려받는 동안에도 쿄라를 쓸 수 있습니다.`
              : `Download the AI engines and voices${total ? ` (about ${bytes(total, false)})` : ''} once; afterwards everything runs offline. You can use Kyora while they download.`)}
            {setup && setup.items.length > 0 && (
              <div style={{ width: '100%', display: 'flex', flexDirection: 'column', gap: 8, maxHeight: 220, overflowY: 'auto' }} className="holo-scroll">
                {setup.items.map((item) => <DownloadRow key={item.id} item={item} ko={ko} />)}
                {setup.running && (
                  <span style={{ ...mono(10), color: css(Holo.ice, 0.7), textAlign: 'center' }}>
                    {`${bytes(setup.bytesPerSecond, ko)}/s${setup.secondsLeft != null ? ` · ${duration(setup.secondsLeft, ko)}` : ''}`}
                  </span>
                )}
                {setup.error && <span style={{ ...mono(10), color: css(Holo.red), textAlign: 'center' }}>{setup.error}</span>}
              </div>
            )}
            <div style={{ display: 'flex', gap: 8 }}>
              {!setup?.running && !setup?.done && primary(ko ? '내려받기' : 'Download', () => { void act('startSetup'); })}
              {(setup?.running || setup?.done) ? primary(ko ? '다음' : 'Next', () => setStep(2)) : secondary(ko ? '나중에' : 'Later', () => setStep(2))}
            </div>
          </>
        )}
        {step >= 2 && (
          <>
            {text(ko ? 'PC 어디서든 Ctrl+Alt+K로 입력창을 열 수 있고, 화면 오른쪽 아래 비상 웨이크 버튼이나 트레이 아이콘으로 언제든 깨울 수 있습니다. PC를 켜면 쿄라가 바탕화면에서 자동으로 시작됩니다.'
              : 'Press Ctrl+Alt+K anywhere to type to me; the emergency wake button at the bottom right and the tray icon wake me at any time. I start on the desktop whenever the PC starts.')}
            {primary(ko ? '시작하기' : 'Begin', () => { void act('completeOnboarding'); })}
          </>
        )}
      </div>
    </HoloPanel>
  );
}
