// Settings (Hologram/SettingsPanel.swift): language, the British voice, listening, whom Kyora answers,
// the language models, the measured coding stats, presence (standby, the floating hologram, starting
// with Windows) and permissions, in the original's order and words. Where the iPad pointed at iOS
// (Apple Intelligence, the iOS Settings app, Shortcuts) the PC names its own counterpart; the setup
// guide explains Windows' ways of waking Kyora instead of the iPad's Shortcuts recipes.
import { useCallback, useEffect, useState, type ReactNode } from 'react';
import { createPortal } from 'react-dom';
import type { CodingRun, SettingsInfo, SettingsRequest } from '../../shared/ipc';
import type { AddresseeMode, LanguageMode } from '../../shared/types';
import { HoloPanel, HUDLabel } from '../hud/Holo';
import { Holo, css, mono, rounded } from '../hud/holoTheme';
import { Icon } from '../hud/icons';
import { act, useKyoraShallow } from '../store';
import { FilledButton, HoloProgress, HoloSlider, HoloToggle, PanelContainer, SegmentedPicker, TextButton } from './common';

const BRITISH_VOICES = ['bf_emma', 'bf_isabella', 'bf_alice', 'bf_lily'];

/** `group(title) { … }`: an amber label over the content, on a faint rounded card. */
function Group({ title, children }: { title: string; children: ReactNode }) {
  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 8, padding: 12, borderRadius: 10, background: 'rgba(255,255,255,0.03)' }}>
      <HUDLabel text={title} color={Holo.amber} size={10} style={{ whiteSpace: 'normal' }} />
      {children}
    </div>
  );
}

const note = { ...rounded(11), color: css(Holo.ice, 0.6), lineHeight: 1.3 } as const;

function VoiceButton({ voice, selected, onClick }: { voice: string; selected: boolean; onClick: () => void }) {
  const title = voice.replace('bf_', '').replace(/^./, (c) => c.toUpperCase());
  return (
    <button className="holo-button" onClick={onClick} style={{
      ...mono(11, 'bold'), padding: '6px 10px', borderRadius: 999, border: 0, cursor: 'pointer',
      color: selected ? css(Holo.deep) : css(Holo.cyan), background: selected ? css(Holo.cyan) : css(Holo.cyan, 0.12),
    }}>{title}</button>
  );
}

function CodingStats({ run, message, ko, measure }: { run: CodingRun | null; message: string; ko: boolean; measure: () => void }) {
  const tierName = (t: string) => (t === 'easy' ? (ko ? '쉬움' : 'Easy') : t === 'medium' ? (ko ? '보통' : 'Medium') : (ko ? '어려움' : 'Hard'));
  return (
    <Group title={ko ? '바이브 코딩 스탯 (이 PC에서 실측)' : 'Vibe-coding stats (measured on this PC)'}>
      {run ? (
        <>
          <span style={{ ...mono(15, 'bold'), color: css(Holo.cyan) }}>
            {ko ? `통과 ${run.passed}/${run.total} 과제 · ${Math.round((run.total ? run.passed / run.total : 0) * 100)}%`
              : `Passed ${run.passed}/${run.total} tasks · ${Math.round((run.total ? run.passed / run.total : 0) * 100)}%`}
          </span>
          <span style={{ ...mono(11), color: css(Holo.ice, 0.85) }}>
            {ko ? `첫 답에 바로 통과 ${run.firstTry}/${run.total} · 엔진: ${run.engine}` : `Right on the first answer ${run.firstTry}/${run.total} · engine: ${run.engine}`}
          </span>
          {run.tiers.map((t) => <span key={t.tier} style={{ ...mono(11), color: css(Holo.ice, 0.8) }}>{tierName(t.tier)} {t.passed}/{t.total}</span>)}
          <span style={{ ...mono(10), color: css(Holo.ice, 0.55) }}>
            {new Date(run.date * 1000).toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' })}
          </span>
        </>
      ) : (
        <span style={{ ...mono(11), color: css(Holo.ice, 0.7) }}>{ko ? '아직 측정 결과가 없습니다.' : 'Not measured yet.'}</span>
      )}
      <button className="holo-button" onClick={measure} style={{
        alignSelf: 'flex-start', ...mono(11, 'bold'), padding: '6px 12px', borderRadius: 7, border: 0, cursor: 'pointer',
        color: css(Holo.cyan), background: css(Holo.cyan, 0.15),
      }}>{run ? (ko ? '다시 측정' : 'Measure again') : (ko ? '측정' : 'Measure')}</button>
      {message && <span style={{ ...mono(10), color: css(Holo.amber) }}>{message}</span>}
      <span style={note}>
        {ko ? 'JavaScript 과제 24개(쉬움·보통·어려움 각 8개)를 이 PC의 모델이 직접 풀고, 모델이 보지 못한 숨겨진 테스트 146개로 채점합니다. 모델은 문제와 예시만 보며, 틀리면 예시로만 다섯 번까지 고칩니다(스튜디오 코딩 에이전트와 같은 최대 6번). 숫자는 이 측정에서만 나오며 손으로 넣은 값이 없습니다. Opus 5.5 같은 클라우드 모델은 실행하지 않으므로 비교 수치는 표시하지 않습니다.'
          : '24 JavaScript tasks (8 easy, 8 medium, 8 hard) are solved by the model on this PC and scored by 146 hidden tests it never sees. It gets the task and examples only, and may fix its answer up to five times from the examples (the same six-answer budget as the studio\'s coding agent). Every number comes from this measurement; none is written in by hand. No cloud model such as Opus 5.5 is run, so no comparison with one is shown.'}
      </span>
    </Group>
  );
}

/** The setup guide (SetupGuideView): how Windows wakes and starts Kyora, in place of the iPad's
 *  Shortcuts, AssistiveTouch and automation recipes. */
function SetupGuide({ ko, close }: { ko: boolean; close: () => void }) {
  const sections: [string, string[]][] = ko ? [
    ['1. 어디서나 깨우기', ['쿄라는 켜져 있는 동안 늘 듣고 있습니다. "Wake up Kyora" 또는 "쿄라 일어나"라고 부르십시오.',
      'Ctrl+Alt+K로 어디서든 입력창을 열고, Ctrl+Alt+Space로 쿄라 화면을 앞으로 불러옵니다(Esc를 누르면 다시 바탕화면으로).',
      '실행 창(Win+R)이나 바로 가기에서 kyora://wake 를 열어도 깨어납니다. kyora://ask?text=질문 은 바로 묻습니다.']],
    ['2. 항상 떠 있는 비상 웨이크 버튼', ['화면 오른쪽 아래의 주황색 버튼은 모든 창 위에 떠 있습니다. 한 번 누르면 쿄라가 깨어나 듣기 시작합니다.',
      '작업 표시줄의 쿄라 아이콘 메뉴에서도 깨우기·입력·대기를 고를 수 있습니다.']],
    ['3. 자동 실행', ['Windows에 로그인하면 쿄라가 자동으로 시작해 바탕화면에 자리 잡습니다. 위의 "Windows를 켜면 자동 실행" 또는 작업 표시줄 아이콘 메뉴에서 끄고 켤 수 있습니다.']],
    ['4. 3D 공간을 배경화면으로', ['"배경화면으로 저장해"라고 말하면 지금의 3D 공간이 Windows 바탕화면 배경으로 바로 설정되고, 문서 › Kyora 폴더에 그림으로도 저장됩니다.',
      '"바탕화면에 고정해"라고 하면 3D 공간이 바탕화면 자리(아이콘 뒤)에 그대로 머뭅니다.']],
    ['5. Kyora Bridge (시스템 설정·다른 앱 제어)', ['와이파이·블루투스·다크 모드·알림·절전 모드는 브리지 없이 바로 제어합니다.',
      '그 밖의 동작은 문서 › Kyora › Bridge 폴더에 PowerShell(.ps1) 또는 .cmd 스크립트를 넣으면, 아이패드의 단축어처럼 이름으로 불러 실행할 수 있습니다.']],
  ] : [
    ['1. Wake me from anywhere', ['I listen whenever I am on. Say "Wake up Kyora".',
      'Ctrl+Alt+K opens the text field anywhere; Ctrl+Alt+Space brings my screen to the front (Esc puts it back on the desktop).',
      'Opening kyora://wake from Run (Win+R) or a shortcut wakes me too; kyora://ask?text=… asks straight away.']],
    ['2. Always-on-screen wake button', ['The orange button at the bottom right floats over every window. One click wakes me and I start listening.',
      'The Kyora icon in the taskbar also offers wake, type and standby.']],
    ['3. Auto-start', ['I start when you sign in to Windows and settle on the desktop. Turn it off or on with "Start with Windows" above or in the taskbar icon\'s menu.']],
    ['4. 3D workspace as wallpaper', ['Say "set as wallpaper" and the 3D workspace becomes the Windows desktop background at once; a picture is also saved in Documents › Kyora.',
      'Say "pin to the desktop" and the 3D workspace stays where the desktop is, behind the icons.']],
    ['5. Kyora Bridge (system settings & other apps)', ['Wi-Fi, Bluetooth, dark mode, notifications and battery saver work without a bridge.',
      'For anything else, put a PowerShell (.ps1) or .cmd script in Documents › Kyora › Bridge and call it by name, as the iPad called its shortcuts.']],
  ];
  // A sheet over the whole HUD (in a portal: the panel's slide must not carry it).
  return createPortal(
    <div onClick={close} style={{ position: 'fixed', inset: 0, background: 'rgba(0,0,0,0.45)', display: 'flex', alignItems: 'center', justifyContent: 'center', zIndex: 30 }}>
      <HoloPanel corner={14} onClick={undefined} style={{ width: 560, maxWidth: '92vw', maxHeight: '86vh', display: 'flex', flexDirection: 'column', padding: 0 }}
        bodyStyle={{ display: 'flex', flexDirection: 'column', minHeight: 0, flex: 1 }}>
        <div onClick={(e) => e.stopPropagation()} style={{ display: 'flex', flexDirection: 'column', minHeight: 0, flex: 1 }}>
          <div style={{ display: 'flex', alignItems: 'center', padding: '14px 16px 8px' }}>
            <span style={{ fontFamily: 'var(--font-sans)', fontSize: 17, fontWeight: 600, color: '#fff', flex: 1, textAlign: 'center', marginLeft: 48 }}>
              {ko ? '설정 가이드' : 'Setup guide'}
            </span>
            <TextButton label={ko ? '닫기' : 'Done'} onClick={close} />
          </div>
          <div className="holo-scroll" style={{ overflowY: 'auto', padding: '4px 16px 16px', display: 'flex', flexDirection: 'column', gap: 14 }}>
            {sections.map(([title, lines]) => (
              <div key={title} style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
                <span style={{ fontFamily: 'var(--font-sans)', fontSize: 13, color: css(Holo.ice, 0.6), textTransform: 'uppercase', letterSpacing: 0.3 }}>{title}</span>
                <div style={{ display: 'flex', flexDirection: 'column', borderRadius: 10, background: 'rgba(255,255,255,0.05)' }}>
                  {lines.map((line, i) => (
                    <span key={i} className="selectable" style={{
                      fontFamily: 'var(--font-sans)', fontSize: 15, color: 'rgba(255,255,255,0.92)', padding: '10px 14px', lineHeight: 1.35,
                      borderTop: i ? '0.5px solid rgba(84,84,88,0.5)' : undefined,
                    }}>{line}</span>
                  ))}
                </div>
              </div>
            ))}
          </div>
        </div>
      </HoloPanel>
    </div>,
    document.body,
  );
}

export function SettingsPanel() {
  const s = useKyoraShallow((x) => ({
    ko: x.currentLanguage === 'ko', languageMode: x.languageMode, kokoroStatus: x.kokoroStatus, kokoroProgress: x.kokoroProgress,
    englishVoice: x.englishVoice, addresseeMode: x.addresseeMode, attentionEnabled: x.attentionEnabled, deepThinkEnabled: x.deepThinkEnabled,
  }));
  const ko = s.ko;
  const [info, setInfo] = useState<SettingsInfo | null>(null);
  const [idle, setIdle] = useState(0);
  const [guide, setGuide] = useState(false);
  const ask = useCallback((r: SettingsRequest) => window.kyora.settings(r).then((i) => { setInfo(i); return i; }), []);
  // .onAppear: read the values (and the idle minutes for the slider); refreshed while open.
  useEffect(() => {
    void ask({ kind: 'get' }).then((i) => setIdle(i.idleMinutes));
    const t = window.setInterval(() => void ask({ kind: 'get' }), 3000);
    return () => window.clearInterval(t);
  }, [ask]);

  const lm = info?.languageModel;
  const modelLine = !lm?.model
    ? (ko ? '언어 모델: 아직 설치되지 않았습니다 (첫 부팅 다운로드가 받습니다)' : "Language model: not installed yet (the first-boot download brings it)")
    : lm.ready
      ? (ko ? `언어 모델: ${lm.model} (이 PC, ${lm.backend}) 사용 가능${lm.tokensPerSecond ? ` · 초당 ${lm.tokensPerSecond.toFixed(0)}토큰` : ''}`
        : `Language model: ${lm.model} (this PC, ${lm.backend}) available${lm.tokensPerSecond ? ` · ${lm.tokensPerSecond.toFixed(0)} tokens/s` : ''}`)
      : (ko ? `언어 모델: ${lm.status}` : `Language model: ${lm.status}`);
  const minutes = idle < 1 ? (ko ? '안 함' : 'never') : `${idle}${ko ? '분' : ' min'}`;

  return (
    <PanelContainer title={ko ? '설정' : 'Settings'} icon="gearshape.fill">
      <div className="holo-scroll" style={{ flex: 1, minHeight: 0, overflowY: 'auto', display: 'flex', flexDirection: 'column', gap: 16, color: '#fff' }}>
        <Group title={ko ? '언어' : 'Language'}>
          <SegmentedPicker<LanguageMode> value={s.languageMode} onChange={(m) => void act('setLanguageMode', m)} options={[
            { value: 'auto', label: ko ? '자동 (입력 언어 따라)' : 'Automatic' }, { value: 'korean', label: '한국어' }, { value: 'english', label: 'English' },
          ]} />
        </Group>

        <Group title={ko ? '영국 여성 음성 (Kokoro 뉴럴 · 로봇 에코 질감)' : 'British lady voice (Kokoro neural · robotic echo texture)'}>
          <span style={{ ...mono(11), color: css(Holo.ice, 0.8) }}>{s.kokoroStatus}</span>
          {s.kokoroProgress != null && <HoloProgress value={s.kokoroProgress} />}
          <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
            {BRITISH_VOICES.map((v) => (
              <VoiceButton key={v} voice={v} selected={s.englishVoice === v} onClick={() => void ask({ kind: 'voiceSample', voice: v })} />
            ))}
          </div>
          {info && !info.kokoroInstalled && s.kokoroProgress == null && (
            <FilledButton label={ko ? 'Kokoro 음성 내려받기 (약 340MB, 1회)' : 'Download Kokoro voice (~340 MB, once)'} onClick={() => void act('startSetup')} />
          )}
          <span style={{ ...mono(10), color: css(Holo.ice, 0.6) }}>
            {ko ? `한국어 음성: ${info?.koreanVoice ?? '—'} · 영어 시스템 대체 음성: ${info?.englishFallbackVoice ?? '—'}`
              : `Korean voice: ${info?.koreanVoice ?? '—'} · English fallback: ${info?.englishFallbackVoice ?? '—'}`}
          </span>
          <span role="button" onClick={() => void ask({ kind: 'open', target: 'voices' })} style={{ ...note, cursor: 'pointer' }}>
            {ko ? '더 자연스러운 한국어 여성 음성은 Windows 설정 › 시간 및 언어 › 음성 › 음성 추가에서 내려받으면 자동 적용됩니다.'
              : 'More voices can be added in Windows Settings › Time & language › Speech › Add voices; they are used automatically.'}
          </span>
        </Group>

        <Group title={ko ? '음성 듣기' : 'Listening'}>
          <HoloToggle label={ko ? '에코 제거 (음성 처리)' : 'Echo cancellation (voice processing)'} on={info?.echoCancellation ?? false}
            onChange={(on) => void ask({ kind: 'set', key: 'echoCancellation', value: on })} />
          <span style={note}>
            {ko ? '마이크가 소리를 못 듣는 기기에서는 자동으로 꺼집니다. 끄면 제 목소리가 마이크에 들어갈 수 있습니다.'
              : 'Turned off automatically if it silences the microphone. When off, my own voice may reach the microphone.'}
          </span>
          <TextButton label={ko ? '음성 인식 다시 시작' : 'Restart listening'} onClick={() => void ask({ kind: 'restartListening' })} />
        </Group>

        <Group title={ko ? '누구에게 하는 말인지 구별' : 'Who you are talking to'}>
          <SegmentedPicker<AddresseeMode> value={s.addresseeMode} onChange={(m) => void act('setAddresseeMode', m)} options={[
            { value: 'smart', label: ko ? '똑똑하게' : 'Smart' }, { value: 'nameOnly', label: ko ? '이름 부를 때만' : 'Only by name' },
            { value: 'everything', label: ko ? '모든 말' : 'Everything' },
          ]} />
          <span style={note}>
            {ko ? "'똑똑하게'는 말의 내용(부탁·질문인지, 다른 분 이름을 불렀는지), 대화 흐름, 목소리로 저에게 하신 말인지 판단합니다. 다른 분과의 대화에는 끼어들지 않습니다. 잘못 판단하면 \"너한테 한 말이야\" 또는 \"너한테 한 말 아니야\"라고 말씀해 주시면 배웁니다."
              : 'Smart weighs the words (a request or question, someone else\'s name), the flow of the conversation and your voice to tell what is meant for me, and stays out of your conversations with others. If I get it wrong, say "I was talking to you" or "I wasn\'t talking to you" and I learn.'}
          </span>
          <HoloToggle label={ko ? '저를 바라보며 말씀하시는지 보기 (카메라)' : 'Notice when you look at me (camera)'} on={s.attentionEnabled}
            onChange={(on) => void act('setAttention', on)} />
          <span style={note}>
            {ko ? '깨어 있는 동안 1초에 몇 번 얼굴 방향만 확인하며 영상은 저장하지 않습니다.' : 'While I am awake, only the direction of your face is checked a few times a second; no images are kept.'}
          </span>
          <span style={{ ...mono(10), color: css(Holo.ice, 0.7) }}>
            {ko ? `목소리: ${info?.addresseeVoice ?? '—'} · 바로잡아 주신 횟수 ${info?.corrections ?? 0}` : `Voice: ${info?.addresseeVoice ?? '—'} · corrections ${info?.corrections ?? 0}`}
          </span>
          <TextButton label={ko ? '배운 것 초기화' : 'Forget what I learned'} onClick={() => { void act('resetAddresseeLearning').then(() => ask({ kind: 'get' })); }} />
        </Group>

        <Group title={ko ? '언어 모델' : 'Language models'}>
          <span style={{ display: 'flex', alignItems: 'flex-start', gap: 6, ...mono(11), color: css(lm?.ready ? Holo.green : Holo.amber) }}>
            <Icon name={lm?.ready ? 'checkmark.seal.fill' : 'exclamationmark.triangle'} size={11} style={{ marginTop: 1 }} />
            <span>{modelLine}</span>
          </span>
          <span style={{ ...mono(11), color: css(Holo.ice, 0.8) }}>{(ko ? '심층 사고 모델: ' : 'Deep-Think model: ') + (info?.deepThinkStatus ?? '—')}</span>
          {info?.recogniser.model && (
            <span style={{ ...mono(11), color: css(Holo.ice, 0.8) }}>{(ko ? '음성 인식: ' : 'Speech recognition: ') + `${info.recogniser.label} (${info.recogniser.status})`}</span>
          )}
          <HoloToggle label={ko ? '심층 사고 모드' : 'Deep-think mode'} on={s.deepThinkEnabled} tint={Holo.amber}
            onChange={(on) => void ask({ kind: 'set', key: 'deepThink', value: on })} />
          <HoloToggle label={ko ? '절전 모델 (Qwen3.5-4B · 배터리·발열에 유리)' : 'Smaller model (Qwen3.5-4B · easier on battery and heat)'} on={info?.ecoModel ?? false}
            onChange={(on) => void ask({ kind: 'set', key: 'ecoModel', value: on })} />
        </Group>

        <CodingStats run={info?.coding ?? null} message={info?.codingMessage ?? ''} ko={ko} measure={() => void ask({ kind: 'measureCoding' })} />

        <Group title={ko ? '상주·백그라운드' : 'Presence'}>
          <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
            <span style={{ fontFamily: 'var(--font-sans)', fontSize: 13, whiteSpace: 'nowrap' }}>{ko ? '대화 후 대기 전환까지' : 'Return to standby after'}</span>
            <HoloSlider value={idle} min={0} max={60} step={1} label={ko ? '대화 후 대기 전환까지' : 'Return to standby after'}
              onChange={setIdle} onCommit={(v) => void ask({ kind: 'set', key: 'idleMinutes', value: v })} />
            <span style={{ ...mono(11), minWidth: 38, textAlign: 'right' }}>{minutes}</span>
          </div>
          <HoloToggle label={ko ? '다른 창 위에 떠 있는 홀로그램 (PiP)' : 'Floating hologram over other windows (PiP)'} on={info?.pipEnabled ?? true}
            onChange={(on) => void ask({ kind: 'set', key: 'pipEnabled', value: on })} />
          {info?.installed && (
            <HoloToggle label={ko ? 'Windows를 켜면 자동 실행' : 'Start with Windows'} on={info.startsWithWindows}
              onChange={(on) => void ask({ kind: 'set', key: 'startsWithWindows', value: on })} />
          )}
          <TextButton label={ko ? '앱 밖 웨이크·자동 실행 설정 가이드' : 'Wake & auto-start setup guide'} onClick={() => setGuide(true)} />
        </Group>

        <Group title={ko ? '권한' : 'Permissions'}>
          <TextButton label={ko ? 'Windows 설정에서 마이크 권한 열기' : 'Open microphone permissions in Windows Settings'} onClick={() => void ask({ kind: 'open', target: 'microphone' })} />
          <TextButton label={ko ? 'Windows 설정에서 카메라 권한 열기' : 'Open camera permissions in Windows Settings'} onClick={() => void ask({ kind: 'open', target: 'camera' })} />
        </Group>
      </div>
      {guide && <SetupGuide ko={ko} close={() => setGuide(false)} />}
    </PanelContainer>
  );
}
