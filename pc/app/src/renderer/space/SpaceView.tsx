// The 3D space's page (ProjectSpaceView in RootView): the three.js space, the command deck at the top
// right, and the object menu (right button: clone, delete, colour). It runs either in the projection
// window that floats above other apps (transparent: the hologram over whatever is behind it; it takes
// the pointer only over its stage, its objects and its deck, and tells the main process where those
// are) or pinned in the desktop's HUD as the full-screen background, as on the iPad.
import { Component, useEffect, useRef, useState, type ReactNode } from 'react';
import type { SpaceAct, SpaceShow } from '../../shared/ipc';
import type { Point2 } from '../../shared/vision';
import { CornerBrackets } from '../hud/Holo';
import { Holo, css, glowFilter, opacity } from '../hud/holoTheme';
import { CommandDeck } from './CommandDeck';
import type { RenderStyle } from './palette';
import { SpaceEngine, type SpaceHost } from './SpaceEngine';
import { Particles } from './particles';

const COLOURS = ['red', 'orange', 'yellow', 'green', 'cyan', 'blue', 'purple', 'gold', 'white'];

function ObjectMenu({ x, y, close, run }: { x: number; y: number; close: () => void; run: (action: string) => void }) {
  const [colours, setColours] = useState(false);
  const item = (label: string, action: string, danger = false) => (
    <button key={action} className="holo-menu-item" onClick={() => { run(action); close(); }} style={danger ? { color: '#ff6b6e' } : undefined}>{label}</button>
  );
  return (
    <div data-space-ui onPointerDown={(e) => e.stopPropagation()} className="holo-menu"
      style={{ position: 'fixed', left: x, top: y, zIndex: 20 }}>
      {item('Clone · 복제', 'clone')}
      {item('Delete · 삭제', 'delete', true)}
      <div className="holo-menu-divider" />
      <button className="holo-menu-item" onClick={() => setColours((c) => !c)}>Colour · 색상 <span>›</span></button>
      {colours && COLOURS.map((c) => item(c[0].toUpperCase() + c.slice(1), `color:${c}`))}
    </div>
  );
}

interface HandState { on: boolean; points: Point2[]; reticle: { x: number; y: number } | null; pinching: boolean }
const NO_HANDS: HandState = { on: false, points: [], reticle: null, pinching: false };

/** HUDViews.HandOverlay: the fingertip dots (thumb and index bright, wrist and knuckle faint) and the
 *  manipulation reticle (amber while pinching), over the space and under its deck. */
function HandOverlay({ hands }: { hands: HandState }) {
  const tint = hands.pinching ? Holo.amber : Holo.cyan;
  return (
    <div style={{ position: 'absolute', inset: 0, pointerEvents: 'none', overflow: 'hidden' }}>
      {hands.on && hands.points.map((p, i) => {
        const bright = i % 4 < 2;
        const d = bright ? 12 : 7;
        return (
          <div key={i} style={{
            position: 'absolute', left: `calc(${p.x * 100}% - ${d / 2}px)`, top: `calc(${p.y * 100}% - ${d / 2}px)`, width: d, height: d,
            borderRadius: '50%', background: css(bright ? Holo.cyan : opacity(Holo.ice, 0.4)), filter: glowFilter(Holo.cyan, 6),
          }} />
        );
      })}
      {hands.reticle && (
        <div style={{ position: 'absolute', left: hands.reticle.x - 30, top: hands.reticle.y - 30, width: 60, height: 60, filter: glowFilter(tint, 8) }}>
          <div style={{ position: 'absolute', left: 8, top: 8, width: 44, height: 44, boxSizing: 'border-box', borderRadius: '50%', border: `2px solid ${css(tint)}` }} />
          <div style={{ position: 'absolute', left: 25, top: 25, width: 10, height: 10, borderRadius: '50%', background: css(tint, 0.35) }} />
          <CornerBrackets tint={Holo.cyan} length={8} width={1.5} inset={0} />
        </div>
      )}
    </div>
  );
}

export function SpaceView({ mode, showDeck }: { mode: 'overlay' | 'pinned'; showDeck: boolean }) {
  const canvas = useRef<HTMLCanvasElement>(null);
  const deck = useRef<HTMLDivElement>(null);
  const engineRef = useRef<SpaceEngine | null>(null);
  const [style, setStyle] = useState<RenderStyle>('auto');
  const [menu, setMenu] = useState<{ id: string; x: number; y: number } | null>(null);
  const [failed, setFailed] = useState(false);
  const [hands, setHands] = useState<HandState>(NO_HANDS);
  const menuRef = useRef(menu);
  menuRef.current = menu;

  useEffect(() => {
    // A drag (mouse or hand) and a two-hand gesture move the object here at once and tell the core the
    // newest state at most 30 times a second.
    const pending = new Map<string, SpaceAct>();
    let flushTimer = 0;
    const flush = () => {
      window.clearTimeout(flushTimer);
      flushTimer = 0;
      const acts = [...pending.values()];
      pending.clear();
      return Promise.all(acts.map((a) => window.kyora.space.act(a)));
    };
    const later = (act: SpaceAct) => {
      pending.set(act.op, act);
      if (!flushTimer) flushTimer = window.setTimeout(() => void flush(), 33);
    };
    let lastAzimuth = NaN;
    const host: SpaceHost = {
      mesh: (shape, size, param) => window.kyora.space.mesh(shape, size, param),
      select: (id) => void window.kyora.space.act({ op: 'select', id }),
      beginManipulation: () => void window.kyora.space.act({ op: 'begin' }),
      drag: (id, position) => later({ op: 'drag', id, position }),
      endManipulation: () => void flush().then(() => window.kyora.space.act({ op: 'end' })),
      scaleBy: (id, factor) => void window.kyora.space.act({ op: 'scaleBy', id, factor }),
      rotateBy: (id, degrees) => void window.kyora.space.act({ op: 'rotateBy', id, degrees }),
      scaleTo: (id, scale) => later({ op: 'scaleTo', id, scale }),
      rotationY: (id, degrees) => later({ op: 'rotationY', id, degrees }),
      contextMenu: (id, x, y) => setMenu({ id, x, y }),
      cameraChanged: (azimuth) => {
        if (Math.abs(azimuth - lastAzimuth) < 0.01) return;
        lastAzimuth = azimuth;
        window.kyora.space.report({ azimuth });
      },
    };
    let engine: SpaceEngine;
    try {
      engine = new SpaceEngine(canvas.current!, host, { transparent: mode === 'overlay' });
    } catch (e) {
      // No WebGL here (a graphics driver that refuses it): say so instead of taking the HUD down.
      console.error('3D space unavailable', e);
      setFailed(true);
      window.kyora.space.report({ ready: true });
      return;
    }
    engineRef.current = engine;
    // For the automated checks (they look where objects are on the screen).
    (window as unknown as { __kyoraSpace?: SpaceEngine }).__kyoraSpace = engine;
    const particles = new Particles(engine);
    // The hand overlay: the reticle (where the hands point, CSS px of the page) and the fingertip dots.
    engine.onReticle = () => {
      const r = canvas.current!.getBoundingClientRect();
      const at = engine.reticle ? { x: engine.reticle.x - r.left, y: engine.reticle.y - r.top } : null;
      setHands((h) => (h.reticle?.x === at?.x && h.reticle?.y === at?.y && h.pinching === engine.reticlePinching
        ? h : { ...h, reticle: at, pinching: engine.reticlePinching }));
    };
    const resize = () => engine.resize(canvas.current!.clientWidth, canvas.current!.clientHeight);
    const observer = new ResizeObserver(resize);
    observer.observe(canvas.current!);
    resize();

    const offShow = window.kyora.space.onShow((s: SpaceShow) => {
      if (s.style !== engine.style) { engine.style = s.style; setStyle(s.style); }
      void engine.show(s.document, s.rebuild ?? []).then(() => {
        if (s.frame) engine.frameAll(true);
        for (const id of s.spawned ?? []) particles.burst(id);
      });
    });
    const offCommand = window.kyora.space.onCommand((cmd) => {
      switch (cmd.op) {
        case 'resetCamera': engine.resetCamera(); break;
        case 'style': engine.setStyle(cmd.style); setStyle(cmd.style); break;
        case 'snapshot': window.kyora.space.report({ snapshot: cmd.id, dataURL: engine.snapshot() }); break;
        case 'glb': void engine.exportGLB().then((base64) => window.kyora.space.report({ glb: cmd.id, base64 })); break;
        case 'enter': particles.enter(cmd.from).then(() => window.kyora.space.report({ entered: true })); break;
        case 'exit': particles.exit(cmd.to).then(() => window.kyora.space.report({ exited: true })); break;
        case 'hands': engine.handEvents(cmd.events); break;
        case 'handOverlay': setHands((h) => (cmd.on ? { ...h, on: true, points: cmd.points } : NO_HANDS)); break;
        default: break;
      }
    });

    // Floating above other apps: where this page takes the pointer (its stage, objects, deck and menu),
    // as a coarse grid the main process checks the pointer against.
    let maskTimer = 0;
    if (mode === 'overlay') {
      const cols = 96, rows = 54;
      const scratch = document.createElement('canvas');
      scratch.width = cols; scratch.height = rows;
      const g = scratch.getContext('2d', { willReadFrequently: true })!;
      let last = '';
      maskTimer = window.setInterval(() => {
        const w = canvas.current!.clientWidth, h = canvas.current!.clientHeight;
        if (!w || !h) return;
        const sx = cols / w, sy = rows / h;
        g.clearRect(0, 0, cols, rows);
        g.fillStyle = '#fff';
        const shapes = engine.interactiveShapes();
        if (shapes.stage.length > 2) {
          g.beginPath();
          shapes.stage.forEach((p, i) => (i ? g.lineTo(p.x * sx, p.y * sy) : g.moveTo(p.x * sx, p.y * sy)));
          g.closePath();
          g.fill();
        }
        for (const b of shapes.boxes) g.fillRect(b.x * sx, b.y * sy, b.w * sx, b.h * sy);
        for (const el of document.querySelectorAll('[data-space-ui]')) {
          const r = (el as HTMLElement).getBoundingClientRect();
          g.fillRect(r.left * sx - 1, r.top * sy - 1, r.width * sx + 2, r.height * sy + 2);
        }
        const data = g.getImageData(0, 0, cols, rows).data;
        let cells = '';
        for (let i = 0; i < cols * rows; i++) cells += data[i * 4 + 3] > 40 ? '1' : '0';
        if (cells !== last) { last = cells; window.kyora.space.report({ mask: { cols, rows, cells } }); }
      }, 150);
    }
    const closeMenu = (e: PointerEvent) => { if (menuRef.current && !(e.target as HTMLElement).closest('.holo-menu')) setMenu(null); };
    window.addEventListener('pointerdown', closeMenu, true);
    // Ready: the main process sends the document and starts the entrance.
    window.kyora.space.report({ ready: true });
    return () => {
      void flush();
      offShow(); offCommand(); observer.disconnect(); window.clearInterval(maskTimer);
      window.removeEventListener('pointerdown', closeMenu, true);
      particles.dispose();
      engine.dispose();
      engineRef.current = null;
    };
  }, [mode]);

  return (
    <div style={{ position: 'absolute', inset: 0 }}>
      <canvas ref={canvas} style={{ position: 'absolute', inset: 0, width: '100%', height: '100%', display: 'block' }} />
      {(hands.on || hands.reticle) && <HandOverlay hands={hands} />}
      {failed && <SpaceUnavailable />}
      {showDeck && (
        <div ref={deck} data-space-ui style={{ position: 'absolute', top: 56, right: 18, width: 300, maxHeight: '62%', display: 'flex', flexDirection: 'column' }}>
          <CommandDeck renderStyle={style} />
        </div>
      )}
      {menu && (
        <ObjectMenu x={menu.x} y={menu.y} close={() => setMenu(null)}
          run={(action) => void window.kyora.space.act({ op: 'context', id: menu.id, action })} />
      )}
    </div>
  );
}

/** Said honestly when this PC cannot draw the space (WebGL refused by the graphics driver). */
function SpaceUnavailable() {
  return (
    <div data-space-ui style={{
      position: 'absolute', left: '50%', top: '40%', transform: 'translate(-50%, -50%)', padding: '14px 18px', borderRadius: 12,
      background: 'rgba(5,23,41,0.85)', boxShadow: 'inset 0 0 0 1px rgba(0,229,255,0.45)', color: '#bff3ff',
      fontFamily: 'var(--font-mono)', fontSize: 12, textAlign: 'center', lineHeight: 1.5,
    }}>
      3D 공간을 그릴 수 없습니다 — 그래픽 드라이버를 최신으로 업데이트해 주십시오.<br />
      The 3D space can't be drawn on this PC — please update the graphics driver.
    </div>
  );
}

/** Whatever goes wrong inside the space stays inside it (the HUD around it keeps working). */
export class SpaceBoundary extends Component<{ children: ReactNode }, { failed: boolean }> {
  override state = { failed: false };
  static getDerivedStateFromError() { return { failed: true }; }
  override componentDidCatch(e: unknown) { console.error('3D space failed', e); }
  override render() { return this.state.failed ? <SpaceUnavailable /> : this.props.children; }
}

/** The projection window's page: the space alone over a transparent window. */
export function ProjectionPage() {
  return <SpaceBoundary><SpaceView mode="overlay" showDeck /></SpaceBoundary>;
}

/** Pinned to the desktop: the space as the background of the HUD, under its status bar and chat. */
export function PinnedSpace({ showDeck }: { showDeck: boolean }) {
  return <SpaceBoundary><SpaceView mode="pinned" showDeck={showDeck} /></SpaceBoundary>;
}
