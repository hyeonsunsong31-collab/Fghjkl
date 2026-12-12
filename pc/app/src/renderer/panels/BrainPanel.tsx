// The neural core (Hologram/BrainPanel.swift): the 206-billion-neuron synaptic-perceptron brain as a
// rotating 3D point cloud (cortex shell, subcortical core with the thalamus, folded cerebellum) with
// the lattice's live spikes, the census by system, the neuromodulators and the output-control score.
// The cloud's points come from the original Swift code in kyora-core (the same lattice sampling and
// anatomical mapping); this draws them with the original's projection, sizes and colours.
import { useCallback, useEffect, useRef, useState } from 'react';
import type { BrainCloudInfo, BrainNumbers, LatticeTick } from '../../shared/ipc';
import { HoloCanvas } from '../hud/HoloCanvas';
import { Holo, css, glowFilter, mono, type RGBA } from '../hud/holoTheme';
import { useKyora } from '../store';
import { PanelContainer } from './common';

const PURPLE: RGBA = { r: 0.749, g: 0.353, b: 0.949, a: 1 }; // Color.purple (dark)

/** BrainPanel.color(_:) by system name. */
export function systemColor(name: string): RGBA {
  switch (name) {
    case 'cortex': return Holo.cyan;
    case 'cerebellum': return { r: 0.62, g: 0.45, b: 1, a: 1 };
    case 'thalamus': return Holo.amber;
    case 'basalGanglia': return Holo.green;
    case 'hippocampus': return { r: 1, g: 0.45, b: 0.75, a: 1 };
    case 'amygdala': return Holo.red;
    case 'hypothalamus': return { r: 1, g: 0.9, b: 0.4, a: 1 };
    default: return Holo.ice; // brainstem
  }
}

/** BrainPanel.short(_:): 1.2B, 3.4M, or the number itself. */
export function short(n: number): string {
  if (n >= 1e9) return `${(n / 1e9).toFixed(1)}B`;
  if (n >= 1e6) return `${(n / 1e6).toFixed(1)}M`;
  return n.toLocaleString();
}

/** The spin and the tilt: 0.15 rad a second plus what the drag turned (BrainPanel.yaw / pitch). */
export function yaw(base: number, dragX: number, time: number): number { return base + dragX * 0.01 + (time % 10_000) * 0.15; }
export function pitch(dragY: number): number { return -0.25 + dragY * 0.005; }

/** BrainCloudCanvas.Projection: rotate (yaw, then pitch), perspective 1 / (2.6 − z). */
export function projector(yawAngle: number, pitchAngle: number, w: number, h: number) {
  const cy = Math.cos(yawAngle), sy = Math.sin(yawAngle), cp = Math.cos(pitchAngle), sp = Math.sin(pitchAngle);
  const scale = Math.min(w, h) * 0.36;
  const cx0 = w / 2, cy0 = h / 2;
  return (x: number, y: number, z: number) => {
    const x1 = x * cy + z * sy;
    const z1 = z * cy - x * sy;
    const y2 = y * cp - z1 * sp;
    const z2 = y * sp + z1 * cp;
    const depth = 1 / (2.6 - z2);
    const k = scale * depth * 2.2;
    return { x: x1 * k + cx0, y: cy0 - y2 * k, depth };
  };
}

function Cloud({ cloud, tick }: { cloud: BrainCloudInfo | null; tick: React.MutableRefObject<LatticeTick | null> }) {
  const [drag, setDrag] = useState({ x: 0, y: 0 });
  const base = useRef(0);
  const dragRef = useRef(drag);
  dragRef.current = drag;
  const start = useRef<{ x: number; y: number } | null>(null);
  const colours = useRef<string[][]>([]);

  const draw = useCallback((ctx: CanvasRenderingContext2D, w: number, h: number, time: number) => {
    if (!cloud) return;
    const d = dragRef.current;
    const project = projector(yaw(base.current, d.x, time), pitch(d.y), w, h);
    if (!colours.current.length) colours.current = cloud.systems.map((s) => [css(systemColor(s.name))]);
    const t = tick.current;
    const active = new Set(t?.hits ?? []);
    const p = cloud.positions;
    for (let i = 0; i < cloud.count; i++) {
      const q = project(p[i * 3], p[i * 3 + 1], p[i * 3 + 2]);
      const on = active.has(i);
      const diameter = on ? 3.2 : 1.1 + q.depth;
      ctx.globalAlpha = on ? 1 : Math.min(1, 0.25 + q.depth * 0.5);
      ctx.fillStyle = colours.current[cloud.systemOf[i]]?.[0] ?? '#fff';
      ctx.beginPath();
      ctx.arc(q.x, q.y, diameter / 2, 0, Math.PI * 2);
      ctx.fill();
    }
    // Live spikes from the lattice simulator, near their region.
    const spikes = t?.spikePositions ?? [];
    ctx.fillStyle = '#fff';
    for (let j = 0; j * 3 + 2 < spikes.length && j < 160; j++) {
      const q = project(spikes[j * 3], spikes[j * 3 + 1], spikes[j * 3 + 2]);
      ctx.globalAlpha = 0.5 + 0.5 * Math.sin(time * 12 + j);
      ctx.beginPath();
      ctx.arc(q.x, q.y, 2.5, 0, Math.PI * 2);
      ctx.fill();
    }
    ctx.globalAlpha = 1;
  }, [cloud, tick]);

  return (
    <div
      onPointerDown={(e) => { (e.currentTarget as HTMLElement).setPointerCapture(e.pointerId); start.current = { x: e.clientX, y: e.clientY }; }}
      onPointerMove={(e) => { if (start.current) setDrag({ x: e.clientX - start.current.x, y: e.clientY - start.current.y }); }}
      onPointerUp={(e) => {
        if (!start.current) return;
        base.current += (e.clientX - start.current.x) * 0.01;
        start.current = null;
        setDrag({ x: 0, y: 0 });
      }}
      style={{ flex: 1, minWidth: 260, minHeight: 260, cursor: 'grab', touchAction: 'none' }}>
      <HoloCanvas draw={draw} fps={30} style={{ filter: glowFilter(Holo.cyan, 6) }} />
    </div>
  );
}

function StatRow({ title, value }: { title: string; value: string }) {
  return (
    <div style={{ display: 'flex', alignItems: 'baseline', gap: 8 }}>
      <span style={{ ...mono(10), color: css(Holo.ice, 0.7) }}>{title}</span>
      <div style={{ flex: 1 }} />
      <span style={{ ...mono(11, 'bold'), color: css(Holo.cyan), whiteSpace: 'nowrap' }}>{value}</span>
    </div>
  );
}

function Modulator({ name, value, color }: { name: string; value: number; color: RGBA }) {
  return (
    <div style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
      <span style={{ ...mono(9, 'bold'), color: css(color), width: 34 }}>{name}</span>
      <div style={{ flex: 1, height: 6, borderRadius: 3, background: 'rgba(255,255,255,0.06)', overflow: 'hidden' }}>
        <div style={{ width: `${Math.max(0, Math.min(1, value)) * 100}%`, height: '100%', borderRadius: 3, background: css(color, 0.8) }} />
      </div>
    </div>
  );
}

const divider = <div style={{ height: 1, background: css(Holo.cyan, 0.3), margin: '2px 0' }} />;

export function BrainPanel() {
  const ko = useKyora((s) => s.currentLanguage === 'ko');
  const [cloud, setCloud] = useState<BrainCloudInfo | null>(null);
  const [numbers, setNumbers] = useState<BrainNumbers | null>(null);
  const [tickInfo, setTickInfo] = useState<LatticeTick | null>(null);
  const tick = useRef<LatticeTick | null>(null);

  // .onAppear(perform: prepare): the cloud once, then the brain's numbers and the lattice as they change.
  useEffect(() => {
    let live = true;
    void window.kyora.brain({ kind: 'cloud' }).then((c) => { if (live) setCloud(c); });
    const refresh = () => void window.kyora.brain({ kind: 'stats' }).then((n) => { if (live && n) setNumbers(n); });
    refresh();
    const timer = window.setInterval(refresh, 1000);
    const off = window.kyora.onLatticeTick((t) => { tick.current = t as LatticeTick; setTickInfo(t as LatticeTick); });
    return () => { live = false; window.clearInterval(timer); off(); };
  }, []);

  const n = numbers;
  const m = n?.modulators;
  return (
    <PanelContainer title={ko ? '신경 코어 · 시냅스 퍼셉트론 3D 뇌' : 'Neural core · synaptic-perceptron 3D brain'} icon="brain.head.profile">
      <div style={{ display: 'flex', alignItems: 'stretch', gap: 14, flex: 1, minHeight: 0 }}>
        <Cloud cloud={cloud} tick={tick} />
        <div style={{ width: 250, flex: 'none', display: 'flex', flexDirection: 'column', gap: 8, overflowY: 'auto' }} className="holo-scroll">
          <StatRow title={ko ? '총 퍼셉트론' : 'Total perceptrons'} value={cloud ? Number(cloud.totalNeurons).toLocaleString() : '—'} />
          <StatRow title={ko ? '논리 시냅스' : 'Logical synapses'} value={cloud ? Number(cloud.logicalSynapses).toExponential(2) : '—'} />
          <StatRow title={ko ? '상시 계산 코어' : 'Dense core'} value={n ? `${n.coreNeurons.toLocaleString()} · ${n.coreSynapses.toLocaleString()} syn` : '—'} />
          <StatRow title={ko ? '학습된 Δw' : 'Learned Δw'} value={n ? n.plasticity.toLocaleString() : '—'} />
          <StatRow title={ko ? '출력 제어 점수' : 'Output control'} value={n ? `${Math.trunc(n.controlScore * 100)}%` : '—'} />
          <StatRow title={ko ? '결정 수' : 'Decisions'} value={n ? n.decisionsMade.toLocaleString() : '—'} />
          {divider}
          {(cloud?.systems ?? []).map((s) => {
            const a = tickInfo?.activity?.[s.name];
            return (
              <div key={s.name} style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                <span style={{ width: 7, height: 7, borderRadius: 4, background: css(systemColor(s.name)), flex: 'none' }} />
                <span style={{ ...mono(10), color: 'rgba(255,255,255,0.85)' }}>{ko ? s.korean : s.name}</span>
                <div style={{ flex: 1 }} />
                <span style={{ ...mono(10), color: css(Holo.ice, 0.7) }}>{short(Number(s.neurons))}</span>
                {a !== undefined && <span style={{ ...mono(9), color: css(Holo.amber) }}>⚡︎{a}</span>}
              </div>
            );
          })}
          {divider}
          <Modulator name="DA" value={m ? (m.dopamine + 1) / 2 : 0} color={Holo.green} />
          <Modulator name="ACh" value={m?.acetylcholine ?? 0} color={Holo.cyan} />
          <Modulator name="NE" value={m?.noradrenaline ?? 0} color={Holo.amber} />
          <Modulator name="5-HT" value={m?.serotonin ?? 0} color={PURPLE} />
          {tickInfo && (
            <span style={{ ...mono(9), color: css(Holo.ice, 0.7) }}>
              {ko ? `격자 틱: 스파이크 ${tickInfo.spikes} · 시냅스 이벤트 ${tickInfo.synapticEvents}` : `Lattice tick: ${tickInfo.spikes} spikes · ${tickInfo.synapticEvents} events`}
            </span>
          )}
        </div>
      </div>
    </PanelContainer>
  );
}
