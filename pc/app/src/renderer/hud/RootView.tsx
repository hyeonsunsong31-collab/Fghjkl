// The holographic HUD (Hologram/RootView.swift): hex field and scanlines behind everything; the
// status bar, the core with the waveform or the wake hint, and the chat with the turn cards; the
// mini player and the presence tile at the bottom right; side panels on the left; the emergency
// wake button above it all. Laid out in the screen's work area (the taskbar never covers it).
import { lazy, Suspense, useEffect, useState, type ReactNode } from 'react';
import type { HudLayout, ProbeState } from '../../shared/ipc';
import { act, useKyora, useKyoraShallow } from '../store';
import { HexBackdrop, LiveArcCore, LiveWaveform, PresenceTile, Scanlines } from './Animated';
import { ChatHologram } from './ChatHologram';
import { EmergencyWakeLayer } from './EmergencyWake';
import { HoloPanel, HUDLabel } from './Holo';
import { Holo, css, mono, rounded } from './holoTheme';
import { Icon } from './icons';
import { OnboardingPanel } from './Onboarding';
import { HistoryPanel } from '../panels/HistoryPanel';
import { HelpPanel } from '../panels/HelpPanel';
import { SettingsPanel } from '../panels/SettingsPanel';
import { BrainPanel } from '../panels/BrainPanel';
import { BrowserPanel } from '../panels/BrowserPanel';
import { StudioPanel } from '../panels/StudioPanel';
import { VideoPanel } from '../panels/VideoPanel';
import { InputCheck } from '../panels/InputCheck';
import { KeyboardRouter, useKeyboard } from '../keyboard/KeyboardRouter';
import { KyoraKeyboard, keyboardHeight } from '../keyboard/KyoraKeyboard';
import { StatusBar } from './StatusBar';
import { TurnCards } from './TurnCards';
import { VisionWindow } from './VisionWindow';

/** The 3D space as the HUD's background (three.js loads only when it is first shown). */
const PinnedSpace = lazy(() => import('../space/SpaceView').then((m) => ({ default: m.PinnedSpace })));

function useHudLayout(): HudLayout {
  const [layout, setLayout] = useState<HudLayout>({ insets: { top: 0, right: 0, bottom: 0, left: 0 } });
  useEffect(() => {
    void window.kyora.layout().then(setLayout);
    return window.kyora.onLayout(setLayout);
  }, []);
  return layout;
}

function useWindowSize() {
  const [size, setSize] = useState({ width: window.innerWidth, height: window.innerHeight });
  useEffect(() => {
    const update = () => setSize({ width: window.innerWidth, height: window.innerHeight });
    window.addEventListener('resize', update);
    return () => window.removeEventListener('resize', update);
  }, []);
  return size;
}

/** Small music card (the web player itself plays in a hidden window). */
function MiniPlayer() {
  const song = useKyora((s) => s.nowPlaying);
  const playing = useKyora((s) => s.musicPlaying);
  const ko = useKyora((s) => s.currentLanguage === 'ko');
  if (!song) return null;
  const button = { background: 'none', border: 0, padding: 0, cursor: 'pointer', color: css(Holo.cyan) } as const;
  return (
    <HoloPanel corner={10} style={{ padding: 8 }}>
      <div style={{ display: 'flex', alignItems: 'center', gap: 10, maxWidth: 320 }}>
        <div style={{ display: 'flex', flexDirection: 'column', gap: 2, minWidth: 0 }}>
          <HUDLabel text={ko ? '재생 중' : 'Now playing'} color={Holo.cyan} size={8} />
          <span style={{ ...rounded(12), color: '#fff', display: '-webkit-box', WebkitLineClamp: 2, WebkitBoxOrient: 'vertical', overflow: 'hidden' }}>{song}</span>
        </div>
        <button style={button} aria-label={playing ? 'pause' : 'play'} onClick={() => act('musicPlayPause')}><Icon name={playing ? 'pause.fill' : 'play.fill'} size={15} /></button>
        <button style={button} aria-label="next" onClick={() => act('musicNext')}><Icon name="forward.fill" size={15} /></button>
      </div>
    </HoloPanel>
  );
}

/** The panel views (RootView.panelView). Those not yet ported say so honestly. */
function PanelView({ panel }: { panel: string }) {
  switch (panel) {
    case 'onboarding': return <OnboardingPanel />;
    case 'history': return <HistoryPanel />;
    case 'help': return <HelpPanel />;
    case 'settings': return <SettingsPanel />;
    case 'brain': return <BrainPanel />;
    case 'browser': return <BrowserPanel />;
    case 'studio': return <StudioPanel />;
    case 'video': return <VideoPanel />;
    default: return <ComingPanel panel={panel} />;
  }
}

/** Panels whose content scrolls fill the height they may have (SwiftUI's ScrollView is greedy). */
const FILLS_HEIGHT = new Set(['history', 'help', 'browser', 'settings', 'studio', 'video', 'brain']);

/** Panels that arrive with the next update: said honestly. */
function ComingPanel({ panel }: { panel: string }) {
  const ko = useKyora((s) => s.currentLanguage === 'ko');
  return (
    <HoloPanel style={{ padding: 20 }}>
      <div style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
        <div style={{ display: 'flex', alignItems: 'center' }}>
          <HUDLabel text={panel} color={Holo.cyan} size={11} />
          <div style={{ flex: 1 }} />
          <button onClick={() => act('showPanel', null)} style={{ background: 'none', border: 0, color: css(Holo.cyan), cursor: 'pointer' }}><Icon name="xmark" size={14} /></button>
        </div>
        <span style={{ ...mono(12), color: css(Holo.ice, 0.85) }}>
          {ko ? '이 패널은 다음 업데이트에서 제공됩니다.' : 'This panel arrives with the next update, sir.'}
        </span>
      </div>
    </HoloPanel>
  );
}

/** The screen-check marker: a magenta square in the middle while Kyora checks it is on the desktop. */
/** The screen check's magenta squares, shown for a moment while Kyora sits down in the desktop (only
 *  where no other window covers it; a capture of the screen must find them). */
function ProbeMarker() {
  const [probe, setProbe] = useState<ProbeState>({ on: false });
  useEffect(() => window.kyora.onProbe(setProbe), []);
  if (!probe.on) return null;
  const size = probe.size ?? 96;
  const spots = probe.spots ?? [{ x: 0.5, y: 0.5 }];
  return (
    <>
      {spots.map((s, i) => (
        <div key={i} style={{
          position: 'fixed', left: `${s.x * 100}%`, top: `${s.y * 100}%`, width: size, height: size, marginLeft: -size / 2, marginTop: -size / 2,
          background: '#ff00ff', zIndex: 10000, pointerEvents: 'none',
        }} />
      ))}
    </>
  );
}

export function RootView() {
  const { insets } = useHudLayout();
  const win = useWindowSize();
  useKeyboard();
  const fullWidth = Math.max(0, win.width - insets.left - insets.right);
  // Kyora's own keyboard: everything sits above it.
  const ownKeyboard = KeyboardRouter.visibleOnMainScreen ? keyboardHeight(Math.min(fullWidth, 1100)) + 6 : 0;
  const width = fullWidth;
  const height = Math.max(0, win.height - insets.top - insets.bottom - ownKeyboard);
  const wide = width > 760;
  const s = useKyoraShallow((x) => ({
    spaceOpen: x.spaceOpen, typing: x.typing, awake: x.phase !== 'asleep', ko: x.currentLanguage === 'ko', panel: x.activePanel,
    inputCheck: x.showInputCheck,
    // The 3D space as the HUD's background (pinned, or the HUD is an ordinary window), as on the iPad.
    spaceInHud: x.spaceShown && (x.spacePinned || x.desktopMode === 'window' || x.desktopMode === 'starting'),
    spaceShown: x.spaceShown,
  }));

  let middle: ReactNode;
  if (s.spaceInHud || s.typing) {
    middle = <div style={{ flex: 1, minHeight: 0 }} />;
  } else {
    middle = (
      <>
        <div style={{ flex: 1, minHeight: 0 }} />
        <div style={{ display: 'flex', justifyContent: 'center', flexShrink: 0 }}>
          <LiveArcCore size={Math.min(width, height) * (wide ? 0.34 : 0.5)} onTap={() => act('coreTapped')} onLongPress={() => act('sleep')} />
        </div>
        {!s.awake ? (
          <div style={{ ...mono(12), color: css(Holo.ice, 0.7), textAlign: 'center', lineHeight: 1.2, flexShrink: 0, opacity: s.panel === 'onboarding' ? 0 : 1 }}>
            {s.ko ? '"Wake up Kyora" 라고 말씀하시거나 비상 웨이크 버튼을 누르십시오' : 'Say "Wake up Kyora" or press the emergency wake button'}
          </div>
        ) : (
          <div style={{ display: 'flex', justifyContent: 'center', flexShrink: 0 }}><LiveWaveform width={220} height={28} /></div>
        )}
        <div style={{ flex: 1, minHeight: 0 }} />
      </>
    );
  }

  const panelWidth = s.panel === 'onboarding' ? 560 : !wide ? width : Math.min(s.panel === 'studio' || s.panel === 'video' ? 900 : 640, width * (s.panel === 'studio' || s.panel === 'video' ? 0.7 : 0.55));

  return (
    <div className="hud-root">
      {s.spaceInHud ? <Suspense fallback={null}><PinnedSpace showDeck={wide} /></Suspense> : <HexBackdrop />}
      <Scanlines />
      {ownKeyboard > 0 && (
        <div className="keyboard-enter" style={{ position: 'absolute', left: insets.left, right: insets.right, bottom: insets.bottom + 4, display: 'flex', justifyContent: 'center', padding: '0 6px', zIndex: 8 }}>
          <div style={{ width: '100%', maxWidth: 1100 }}><KyoraKeyboard width={Math.min(fullWidth - 12, 1100)} /></div>
        </div>
      )}
      <div style={{ position: 'absolute', left: insets.left, top: insets.top, right: insets.right, bottom: insets.bottom + ownKeyboard }}>
        <div style={{ position: 'absolute', inset: 0, display: 'flex', flexDirection: 'column', gap: 10, padding: `8px ${wide ? 18 : 10}px` }}>
          <div style={{ flexShrink: 0 }}><StatusBar /></div>
          {middle}
          <div style={{ display: 'flex', alignItems: 'stretch', gap: 10, position: 'relative', flex: '0 1 auto', minHeight: 0 }}>
            <div style={{ display: 'flex', flexDirection: 'column', justifyContent: 'flex-end', gap: 8, width: wide ? 640 : '100%', maxWidth: '100%', minWidth: 0, minHeight: 0 }}>
              {!s.typing && <TurnCards maxHeight={height * 0.3} />}
              <ChatHologram compact={s.spaceInHud && !wide} />
            </div>
            {wide && (
              <>
                <div style={{ flex: 1 }} />
                <div style={{ display: 'flex', flexDirection: 'column', alignItems: 'flex-end', justifyContent: 'flex-end', gap: 8 }}>
                  <MiniPlayer />
                  <PresenceTile width={160} height={90} />
                </div>
              </>
            )}
            {!wide && <div style={{ position: 'absolute', right: 0, top: -70 }}><MiniPlayer /></div>}
          </div>
        </div>
        {/* Live vision and screen sharing, beside the command deck when the 3D space is open (floating or pinned). */}
        <div style={{ position: 'absolute', top: 56, right: (s.spaceShown && wide ? 318 : 0) + (wide ? 18 : 10), zIndex: 4 }}>
          <VisionWindow />
        </div>
        <EmergencyWakeLayer bottom={wide ? 116 : 160} />
        {s.inputCheck && <InputCheck />}
        <ProbeMarker />
        {s.panel && (
          <div style={{
            position: 'absolute', inset: 0, padding: wide ? 24 : 10, display: 'flex', zIndex: 5, pointerEvents: 'none',
            alignItems: 'center', justifyContent: s.panel === 'onboarding' ? 'center' : 'flex-start',
          }}>
            <div key={s.panel} className="panel-enter" style={{
              width: panelWidth, maxWidth: '100%', maxHeight: s.panel === 'onboarding' ? 620 : height * 0.82,
              height: FILLS_HEIGHT.has(s.panel) ? height * 0.82 : undefined, pointerEvents: 'auto', display: 'flex', flexDirection: 'column',
            }}>
              <PanelView panel={s.panel} />
            </div>
          </div>
        )}
      </div>
    </div>
  );
}

