// The top status bar (Hologram/HUDViews.swift, StatusBar): the widest layout that fits — full,
// medium or compact — in a hologram panel.
import { useEffect, useLayoutEffect, useRef, useState, type ReactNode } from 'react';
import { BUILD } from '../../shared/types';
import { useKyora } from '../store';
import { HoloPanel, HUDLabel } from './Holo';
import { Holo, css, glowFilter, mono, opacity, phaseColor } from './holoTheme';
import { Icon } from './icons';

export const BUILD_LABEL = 'BUILD ' + BUILD;

/** SwiftUI's ViewThatFits(in: .horizontal): the first candidate whose natural width fits. */
export function ViewThatFits({ children }: { children: ReactNode[] }) {
  const box = useRef<HTMLDivElement>(null);
  const probes = useRef<(HTMLDivElement | null)[]>([]);
  const [pick, setPick] = useState(0);
  const measure = () => {
    const available = box.current?.clientWidth ?? 0;
    const index = probes.current.findIndex((p) => p && p.scrollWidth <= available + 0.5);
    setPick(index < 0 ? children.length - 1 : index);
  };
  useLayoutEffect(measure);
  useEffect(() => {
    const o = new ResizeObserver(measure);
    if (box.current) o.observe(box.current);
    return () => o.disconnect();
  }, []);
  return (
    <div ref={box} style={{ position: 'relative', width: '100%' }}>
      {children.map((child, i) => (
        <div key={i} ref={(el) => { probes.current[i] = el; }} aria-hidden={i !== pick}
          style={i === pick ? { width: '100%' } : { position: 'absolute', visibility: 'hidden', width: 'max-content', left: 0, top: 0, pointerEvents: 'none' }}>
          {child}
        </div>
      ))}
    </div>
  );
}

function Clock() {
  const [now, setNow] = useState(() => new Date());
  useEffect(() => {
    const id = window.setInterval(() => setNow(new Date()), 1000);
    return () => window.clearInterval(id);
  }, []);
  const text = new Intl.DateTimeFormat(undefined, { hour: 'numeric', minute: '2-digit', second: '2-digit' }).format(now);
  return <span style={{ ...mono(11, 'semibold'), color: css(Holo.ice, 0.8), whiteSpace: 'nowrap', lineHeight: 1.2 }}>{text}</span>;
}

function Identity() {
  const phase = useKyora((s) => s.phase);
  const color = phaseColor(phase);
  return (
    <div style={{ display: 'flex', alignItems: 'center', gap: 6, flex: 'none' }}>
      <span style={{ width: 8, height: 8, borderRadius: 4, background: css(color), filter: glowFilter(color, 6), flex: 'none' }} />
      <HUDLabel text="K.Y.O.R.A" color={Holo.cyan} size={12} />
      <HUDLabel text={BUILD_LABEL} color={opacity(Holo.ice, 0.55)} size={8} />
    </div>
  );
}

function usePhaseText() {
  const phase = useKyora((s) => s.phase);
  const ko = useKyora((s) => s.currentLanguage === 'ko');
  switch (phase) {
    case 'asleep': return ko ? '대기 · "Wake up Kyora"' : 'STANDBY · SAY "WAKE UP KYORA"';
    case 'listening': return ko ? '듣는 중' : 'LISTENING';
    case 'thinking': return ko ? '생각 중' : 'THINKING';
    case 'speaking': return ko ? '말하는 중' : 'SPEAKING';
  }
}

export function StatusBar() {
  const phase = useKyora((s) => s.phase);
  const deepThink = useKyora((s) => s.deepThinkEnabled);
  const song = useKyora((s) => s.nowPlaying);
  const playing = useKyora((s) => s.musicPlaying);
  const mode = useKyora((s) => s.languageMode);
  const current = useKyora((s) => s.currentLanguage);
  const control = useKyora((s) => s.controlScore);
  const phaseText = usePhaseText();
  const color = phaseColor(phase);
  const language = mode === 'auto' ? `AUTO · ${current.toUpperCase()}` : mode === 'korean' ? 'KO' : 'EN';
  const row = (gap: number, children: ReactNode) => <div style={{ display: 'flex', alignItems: 'center', gap, whiteSpace: 'nowrap' }}>{children}</div>;
  const spacer = (min: number) => <div style={{ flex: 1, minWidth: min }} />;
  return (
    <HoloPanel corner={10} style={{ padding: '8px 14px', flex: 'none' }}>
      <ViewThatFits>
        {[
          row(14, <>
            <Identity />
            <HUDLabel text={phaseText} color={color} />
            {spacer(8)}
            {deepThink && <HUDLabel text="DEEP THINK" color={Holo.amber} />}
            {song && (
              <span style={{ display: 'flex', alignItems: 'center', gap: 4, maxWidth: 180, ...mono(10), color: css(Holo.ice, 0.8), overflow: 'hidden' }}>
                <Icon name={playing ? 'music.note' : 'pause'} size={10} />
                <span style={{ overflow: 'hidden', textOverflow: 'ellipsis' }}>{song}</span>
              </span>
            )}
            <HUDLabel text={language} color={Holo.ice} />
            <HUDLabel text={`CTRL ${Math.trunc(control * 100)}%`} color={Holo.green} />
            <Clock />
          </>),
          row(10, <>
            <Identity />
            <HUDLabel text={phaseText} color={color} style={{ overflow: 'hidden', textOverflow: 'ellipsis' }} />
            {spacer(6)}
            <Clock />
          </>),
          row(8, <>
            <Identity />
            {spacer(0)}
          </>),
        ]}
      </ViewThatFits>
    </HoloPanel>
  );
}
