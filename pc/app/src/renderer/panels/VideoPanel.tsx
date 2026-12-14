// The video studio panel (Hologram/VideoPanel.swift): describe a video, pick the look (2D cartoon,
// pixel art, HD-2D, 3D animation, realistic) and the pictures (animation, free photographs, generated
// illustrations), watch it being made, then play, save or show it and ask for changes.
import { useEffect, useState } from 'react';
import type { VideoAction, VideoResultView, VideoSource, VideoStyle, VideoView } from '../../shared/video';
import { VIDEO_STYLES, styleName } from '../../shared/video';
import { Holo, css, mono } from '../hud/holoTheme';
import { Icon } from '../hud/icons';
import { KeyboardRouter } from '../keyboard/KeyboardRouter';
import { useKyora } from '../store';
import { HudTextField, PanelContainer, SegmentedPicker } from './common';

const EMPTY: VideoView = {
  phase: 'idle', stage: 'pictures', progress: 0, preview: null, pixelPreview: false, style: null, hasVideo: false, working: false,
  storyboard: [], current: null, history: [], message: '', korean: false, estimate: 0, startedAt: null, estimatePhrase: '', note: '', available: true,
  images: { installed: false, downloading: false, received: 0, total: 0, error: null, device: null },
};

const gb = (bytes: number) => (bytes / 1e9).toFixed(1);

/** The picture model for generated art (SD-Turbo): what it is, its licence, and its download. */
function ImageModelCard({ view, ko }: { view: VideoView; ko: boolean }) {
  const m = view.images;
  if (m.installed) {
    return <span style={{ ...mono(10), color: css(Holo.green) }}>
      {ko ? `그림 생성 모델 준비됨 (SD-Turbo${m.device ? ` · ${m.device}` : ''}) — 장면마다 그림을 이 PC에서 직접 그립니다.` : `Picture model ready (SD-Turbo${m.device ? ` · ${m.device}` : ''}) — each shot is drawn right here.`}
    </span>;
  }
  const fraction = m.total > 0 ? Math.min(m.received / m.total, 1) : 0;
  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 6, padding: 10, borderRadius: 10, background: 'rgba(255,255,255,0.04)' }}>
      <span style={{ ...mono(11, 'bold'), color: css(Holo.cyan) }}>{ko ? `그림 생성 모델 (SD-Turbo · 약 ${gb(m.total || 2.5e9)} GB)` : `Picture model (SD-Turbo · about ${gb(m.total || 2.5e9)} GB)`}</span>
      <span style={{ ...mono(10), color: css(Holo.ice, 0.75) }}>
        {ko ? '아이패드의 Image Playground처럼 장면마다 그림을 이 PC에서 직접 그립니다(그래픽카드 사용). Stability AI 비상업 라이선스 모델로, 개인·비상업 용도로만 쓸 수 있습니다. 받기를 누르면 이 조건에 동의하는 것입니다.'
          : 'Like the iPad\'s Image Playground, it draws each shot right here (on the graphics card). It is under the Stability AI non-commercial licence: personal, non-commercial use only. Downloading means you accept it.'}
      </span>
      {m.downloading ? (
        <>
          <div style={{ height: 4, borderRadius: 2, background: 'rgba(120,120,128,0.32)', overflow: 'hidden' }}>
            <div style={{ width: `${fraction * 100}%`, height: '100%', background: css(Holo.cyan), transition: 'width .3s' }} />
          </div>
          <span style={{ ...mono(10), color: css(Holo.ice, 0.7) }}>{`${gb(m.received)} / ${gb(m.total)} GB`}</span>
        </>
      ) : (
        <button onClick={() => void video({ kind: 'downloadImages' })} style={{
          ...mono(11, 'bold'), color: css(Holo.cyan), background: 'none', border: 0, padding: 0, cursor: 'pointer', alignSelf: 'flex-start',
          display: 'inline-flex', alignItems: 'center', gap: 5,
        }}><Icon name="square.and.arrow.down" size={12} weight="bold" />{ko ? '받기' : 'Download'}</button>
      )}
      {m.error && <span style={{ ...mono(10), color: css(Holo.amber) }}>{m.error}</span>}
    </div>
  );
}

const video = (a: VideoAction) => window.kyora.video(a);

function Spinner() {
  return <span style={{ width: 12, height: 12, borderRadius: '50%', border: `2px solid ${css(Holo.ice, 0.25)}`, borderTopColor: css(Holo.ice, 0.85), animation: 'holo-spin 0.9s linear infinite', display: 'inline-block', flex: 'none' }} />;
}

function StyleChip({ s, active, ko, onPick }: { s: VideoStyle; active: boolean; ko: boolean; onPick: () => void }) {
  return (
    <button onClick={onPick} style={{
      ...mono(11, 'bold'), padding: '6px 10px', borderRadius: 999, border: 'none', cursor: 'pointer', flex: 'none', whiteSpace: 'nowrap',
      background: active ? css(Holo.cyan, 0.25) : 'rgba(255,255,255,0.05)', boxShadow: `inset 0 0 0 1px ${css(Holo.cyan, active ? 1 : 0.3)}`,
      color: active ? css(Holo.cyan) : css(Holo.ice, 0.8),
    }}>{styleName(s, ko)}</button>
  );
}

function stageName(view: VideoView, ko: boolean): string {
  switch (view.stage) {
    case 'pictures': return ko ? '사진·그림 준비' : 'Gathering pictures';
    case 'sound': return ko ? '음악·효과음·내레이션' : 'Music, sound and narration';
    case 'frames': return ko ? '장면 렌더링' : 'Rendering frames';
    case 'finishing': return ko ? '파일 마무리' : 'Finishing the file';
    case 'checking': return ko ? '품질 검사' : 'Quality check';
  }
}

function remaining(view: VideoView, ko: boolean, now: number): string {
  if (view.startedAt === null || view.progress <= 0.05) return view.estimatePhrase;
  const elapsed = (now - view.startedAt) / 1000;
  const left = Math.max(elapsed / view.progress - elapsed, 1);
  return ko ? `남은 시간 약 ${Math.round(left)}초` : `About ${Math.round(left)} s left`;
}

function details(r: VideoResultView, ko: boolean): string {
  const style = styleName(r.style, ko);
  const seconds = r.seconds.toFixed(0);
  const made = r.renderSeconds.toFixed(0);
  return ko
    ? `${style} · ${seconds}초 · ${r.width}×${r.height} · ${r.fps}fps · ${r.renderer} · 제작 ${made}초`
    : `${style} · ${seconds} s · ${r.width}×${r.height} · ${r.fps} fps · ${r.renderer} · made in ${made} s`;
}

function ProgressCard({ view, ko }: { view: VideoView; ko: boolean }) {
  const [now, setNow] = useState(Date.now());
  useEffect(() => { const t = window.setInterval(() => setNow(Date.now()), 1000); return () => window.clearInterval(t); }, []);
  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 8, padding: 10, borderRadius: 10, background: 'rgba(255,255,255,0.04)' }}>
      <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
        <Spinner />
        <span style={{ ...mono(11, 'bold'), color: css(Holo.cyan) }}>{stageName(view, ko)}</span>
        <span style={{ flex: 1 }} />
        <button onClick={() => void video({ kind: 'cancel' })} style={{ ...mono(11, 'bold'), color: css(Holo.amber), background: 'none', border: 0, cursor: 'pointer', padding: 0 }}>
          {ko ? '중지' : 'Stop'}
        </button>
      </div>
      <div style={{ height: 4, borderRadius: 2, background: 'rgba(120,120,128,0.32)', overflow: 'hidden' }}>
        <div style={{ width: `${Math.round(Math.min(Math.max(view.progress, 0), 1) * 1000) / 10}%`, height: '100%', background: css(Holo.cyan), borderRadius: 2, transition: 'width 0.25s linear' }} />
      </div>
      <span style={{ ...mono(10), color: css(Holo.ice, 0.7) }}>{remaining(view, ko, now)}</span>
      {view.preview && (
        <img src={view.preview} alt="" style={{ width: '100%', borderRadius: 8, imageRendering: view.pixelPreview ? 'pixelated' : 'auto', display: 'block' }} />
      )}
    </div>
  );
}

function ResultCard({ view, ko }: { view: VideoView; ko: boolean }) {
  const r = view.current;
  if (r && !view.working) {
    const link = { ...mono(11, 'bold'), color: css(Holo.cyan), background: 'none', border: 0, cursor: 'pointer', padding: 0, display: 'inline-flex', alignItems: 'center', gap: 5 } as const;
    return (
      <div style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
        <video key={r.fileName} src={r.url} controls preload="metadata" poster={r.thumbnail || undefined}
          style={{ width: '100%', aspectRatio: `${r.width} / ${Math.max(r.height, 1)}`, borderRadius: 10, background: '#000', display: 'block' }} />
        <span style={{ ...mono(13, 'bold'), color: css(Holo.ice) }}>{r.title}</span>
        <span style={{ ...mono(10), color: css(Holo.ice, 0.7) }}>{details(r, ko)}</span>
        <span style={{ ...mono(10), color: css(r.passed ? Holo.green : Holo.amber) }}>{r.report}</span>
        <div style={{ display: 'flex', gap: 14, flexWrap: 'wrap' }}>
          <button style={link} onClick={() => void video({ kind: 'save', id: r.id })}><Icon name="square.and.arrow.down" size={12} weight="bold" />{ko ? '동영상 폴더에 저장' : 'Save to Videos'}</button>
          <button style={link} onClick={() => void video({ kind: 'reveal', id: r.id })}><Icon name="folder" size={12} weight="bold" />{ko ? '폴더에서 보기' : 'Show in folder'}</button>
          <button style={{ ...link, color: '#ff6b6e' }} onClick={() => void video({ kind: 'delete', id: r.id })}><Icon name="trash" size={12} weight="bold" />{ko ? '삭제' : 'Delete'}</button>
        </div>
        {view.note && <span style={{ ...mono(10), color: css(Holo.amber) }}>{view.note}</span>}
        {r.credits.length > 0 && (
          <div style={{ display: 'flex', flexDirection: 'column', gap: 2 }}>
            <span style={{ ...mono(10, 'bold'), color: css(Holo.ice, 0.8) }}>{ko ? '출처' : 'Credits'}</span>
            {r.credits.map((line) => <span key={line} style={{ ...mono(9), color: css(Holo.ice, 0.6) }}>{line}</span>)}
          </div>
        )}
      </div>
    );
  }
  if (view.phase === 'failed' || view.phase === 'cancelled') return <span style={{ ...mono(11), color: css(Holo.amber) }}>{view.message}</span>;
  if (!r && !view.working) {
    return <span style={{ ...mono(11), color: css(Holo.ice, 0.6) }}>
      {ko ? '말이나 글로 영상을 요청하세요. 인터넷 없이 기기에서 바로 만듭니다.' : "Ask for a video by voice or text. It's made right here on the device, no internet needed."}
    </span>;
  }
  return null;
}

export function VideoPanel() {
  const ko = useKyora((s) => s.currentLanguage === 'ko');
  const [view, setView] = useState<VideoView>(EMPTY);
  const [text, setText] = useState('');
  const [style, setStyle] = useState<VideoStyle | null>(null);
  const [source, setSource] = useState<VideoSource>('procedural');
  useEffect(() => {
    void video({ kind: 'state' }).then(setView);
    return window.kyora.onVideoState(setView);
  }, []);

  const send = (typed: string) => {
    const t = typed.replace(/\n/g, ' ').trim();
    setText('');
    if (!t) return;
    void video({ kind: 'request', text: t, style, source });
    KeyboardRouter.hide();
  };

  const pick = (s: VideoStyle) => {
    setStyle(s);
    // With a video made, a new look remakes it.
    if (view.hasVideo && !view.working && !text.trim()) void video({ kind: 'restyle', style: s });
  };

  return (
    <PanelContainer title={ko ? '영상 스튜디오' : 'Video Studio'} icon="film">
      <div className="holo-scroll" style={{ display: 'flex', flexDirection: 'column', gap: 12, overflowY: 'auto', paddingBottom: 8, minHeight: 0, flex: 1 }}>
        <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
          <HudTextField id="video" value={text} onChange={setText} onSubmit={send} style={{ flex: 1 }}
            placeholder={ko ? '어떤 영상을 만들까요? (예: 바닷가를 달리는 강아지, 노을)' : 'Describe a video (e.g. a dog running on a beach at sunset)'} />
          <button aria-label={ko ? '쿄라 키보드' : 'Kyora keyboard'} onClick={() => KeyboardRouter.toggle('video')}
            style={{ background: 'none', border: 0, padding: 0, cursor: 'pointer', color: css(Holo.ice, 0.8), display: 'grid', placeItems: 'center' }}>
            <Icon name="keyboard" size={16} />
          </button>
          <button aria-label={ko ? '영상 만들기' : 'Make the video'} disabled={!text.trim()} onClick={() => send(text)}
            style={{ background: 'none', border: 0, padding: 0, cursor: text.trim() ? 'pointer' : 'default', color: css(Holo.cyan, text.trim() ? 1 : 0.4), display: 'grid', placeItems: 'center' }}>
            <Icon name="film.stack" size={17} />
          </button>
        </div>
        <div className="holo-scroll" style={{ display: 'flex', gap: 6, overflowX: 'auto', flexShrink: 0 }}>
          {VIDEO_STYLES.map((s) => <StyleChip key={s} s={s} ko={ko} active={(style ?? view.style) === s} onPick={() => pick(s)} />)}
        </div>
        <SegmentedPicker value={source} onChange={setSource} options={[
          { value: 'procedural', label: ko ? '애니메이션' : 'Animation' },
          { value: 'internet', label: ko ? '실제 사진' : 'Real photos' },
          { value: 'generated', label: ko ? '생성 그림' : 'Generated art' },
        ]} />
        {source === 'generated' && <ImageModelCard view={view} ko={ko} />}
        {!view.available && (
          <span style={{ ...mono(10), color: css(Holo.amber) }}>
            {ko ? '영상을 만드는 데 필요한 FFmpeg를 아직 내려받는 중입니다.' : 'FFmpeg, which the videos need, is still downloading.'}
          </span>
        )}
        {view.working && <ProgressCard view={view} ko={ko} />}
        <ResultCard view={view} ko={ko} />
        {view.storyboard.length > 0 && (
          <div style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
            <span style={{ ...mono(10, 'bold'), color: css(Holo.ice, 0.8) }}>{ko ? '스토리보드' : 'Storyboard'}</span>
            {view.storyboard.map((line, i) => <span key={i} style={{ ...mono(10), color: css(Holo.ice, 0.65) }}>{line}</span>)}
          </div>
        )}
        {view.history.length > 1 && (
          <div style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
            <span style={{ ...mono(10, 'bold'), color: css(Holo.ice, 0.8) }}>{ko ? '만든 영상' : 'Your videos'}</span>
            <div className="holo-scroll" style={{ display: 'flex', gap: 8, overflowX: 'auto' }}>
              {view.history.map((r) => (
                <button key={r.id} onClick={() => void video({ kind: 'select', id: r.id })} style={{
                  background: 'none', border: 0, padding: 0, cursor: 'pointer', display: 'flex', flexDirection: 'column', gap: 2, flex: 'none',
                  color: view.current?.id === r.id ? css(Holo.cyan) : css(Holo.ice, 0.7), textAlign: 'left',
                }}>
                  {r.thumbnail
                    ? <img src={r.thumbnail} alt="" style={{ width: 112, height: 63, objectFit: 'cover', borderRadius: 6, display: 'block' }} />
                    : <span style={{ width: 112, height: 63, borderRadius: 6, background: 'rgba(255,255,255,0.06)', display: 'block' }} />}
                  <span style={{ ...mono(9), width: 112, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>{r.title}</span>
                </button>
              ))}
            </div>
          </div>
        )}
      </div>
    </PanelContainer>
  );
}
