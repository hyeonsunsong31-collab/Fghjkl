// The local development studio (Hologram/StudioPanel.swift): workspace slots, stacked requests, a
// terminal, files and a live preview, with a link (and its QR code) for web products and files to save
// for everything else. The preview is the product's own page, a native view the main process lays over
// the area this panel keeps for it.
import { useEffect, useRef, useState } from 'react';
import type { StudioView } from '../../shared/ipc';
import { Holo, css, mono, type RGBA } from '../hud/holoTheme';
import { Icon } from '../hud/icons';
import { useKyora } from '../store';
import { HudTextField, MonoButton, PanelContainer, SegmentedPicker } from './common';

const EMPTY: StudioView = {
  workspaces: [], activeID: null, product: null, requests: [], lines: [], files: [], busy: false, preview: null, previewReload: 0,
  shareLink: null, shareQR: null, delivery: null, agentAvailable: false,
};

const studio = (r: Parameters<typeof window.kyora.studio>[0]) => window.kyora.studio(r);
const isKorean = (text: string) => (text.match(/[가-힣]/g)?.length ?? 0) / Math.max(1, text.replace(/\s/g, '').length) > 0.3;

function Spinner() {
  return <span style={{ width: 12, height: 12, borderRadius: '50%', border: `2px solid ${css(Holo.ice, 0.25)}`, borderTopColor: css(Holo.ice, 0.85), animation: 'holo-spin 0.9s linear infinite', display: 'inline-block' }} />;
}

// MARK: Workspace slots

function WorkspaceBar({ view, ko }: { view: StudioView; ko: boolean }) {
  const [renaming, setRenaming] = useState<string | null>(null);
  const [name, setName] = useState('');
  const [menu, setMenu] = useState<{ id: string; x: number; y: number } | null>(null);
  const finish = (n: string) => {
    if (renaming && n.trim()) void studio({ op: 'rename', id: renaming, name: n.trim() });
    setRenaming(null);
  };
  useEffect(() => {
    if (!menu) return;
    const close = () => setMenu(null);
    window.addEventListener('pointerdown', close);
    return () => window.removeEventListener('pointerdown', close);
  }, [menu]);
  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 6, flexShrink: 0 }}>
      <div className="holo-scroll" style={{ display: 'flex', gap: 6, overflowX: 'auto', paddingBottom: 2 }}>
        {view.workspaces.map((ws) => {
          const selected = ws.id === view.activeID;
          return (
            <button key={ws.id} onClick={() => void studio({ op: 'select', id: ws.id })}
              onContextMenu={(e) => { e.preventDefault(); setMenu({ id: ws.id, x: e.clientX, y: e.clientY }); }}
              style={{
                ...mono(11, selected ? 'bold' : 'medium'), color: css(selected ? Holo.cyan : Holo.ice), flex: 'none', cursor: 'pointer',
                padding: '5px 10px', borderRadius: 999, border: 'none', display: 'flex', alignItems: 'center', gap: 4, whiteSpace: 'nowrap',
                background: selected ? css(Holo.cyan, 0.22) : 'rgba(255,255,255,0.05)', boxShadow: `inset 0 0 0 1px ${css(Holo.cyan, selected ? 0.8 : 0.25)}`,
              }}>
              {ws.name}
              {ws.pending > 0 && <span style={{ color: css(Holo.amber) }}>{ws.pending}</span>}
            </button>
          );
        })}
        <button aria-label={ko ? '새 작업공간' : 'New workspace'} onClick={() => void studio({ op: 'new' })} style={{
          width: 30, height: 26, flex: 'none', borderRadius: 999, border: 'none', cursor: 'pointer', background: 'none', color: css(Holo.cyan),
          boxShadow: `inset 0 0 0 1px ${css(Holo.cyan, 0.5)}`, display: 'grid', placeItems: 'center',
        }}><Icon name="plus" size={12} weight="bold" /></button>
      </div>
      {renaming && (
        <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
          <HudTextField id="studio-rename" value={name} onChange={setName} onSubmit={finish} placeholder={ko ? '작업공간 이름' : 'Workspace name'} style={{ flex: 1 }} />
          <MonoButton label={ko ? '확인' : 'OK'} onClick={() => finish(name)} />
          <MonoButton label={ko ? '취소' : 'Cancel'} weight="medium" onClick={() => setRenaming(null)} />
        </div>
      )}
      {menu && (
        <div className="holo-menu" onPointerDown={(e) => e.stopPropagation()} style={{ position: 'fixed', left: menu.x, top: menu.y, zIndex: 30 }}>
          <button className="holo-menu-item" onClick={() => { setName(view.workspaces.find((w) => w.id === menu.id)?.name ?? ''); setRenaming(menu.id); setMenu(null); }}>{ko ? '이름 바꾸기' : 'Rename'}</button>
          <button className="holo-menu-item" style={{ color: '#ff6b6e' }} onClick={() => { void studio({ op: 'delete', id: menu.id }); setMenu(null); }}>{ko ? '삭제' : 'Delete'}</button>
        </div>
      )}
    </div>
  );
}

// MARK: Requests

const STATUS: Record<string, { icon: string; color: RGBA; alpha?: number }> = {
  queued: { icon: 'clock', color: Holo.ice, alpha: 0.7 },
  running: { icon: 'gearshape.2', color: Holo.amber },
  done: { icon: 'checkmark.circle.fill', color: Holo.green },
  failed: { icon: 'exclamationmark.triangle.fill', color: Holo.red },
  cancelled: { icon: 'xmark.circle', color: Holo.ice, alpha: 0.7 },
};

function Requests({ view, ko }: { view: StudioView; ko: boolean }) {
  const [text, setText] = useState('');
  const [formats, setFormats] = useState(false);
  const send = (typed: string) => {
    const t = typed.trim();
    setText('');
    if (t) void studio({ op: 'request', text: t });
  };
  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 8, flex: 1, minHeight: 0 }}>
      <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
        <HudTextField id="studio" value={text} onChange={setText} onSubmit={send} style={{ flex: 1 }}
          placeholder={ko ? '만들거나 고칠 것을 말씀하세요 (예: 파란 뱀 게임)' : 'Describe what to build or change (e.g. a snake game with a blue snake)'} />
        <button aria-label={ko ? '보내기' : 'Send'} disabled={!text.trim()} onClick={() => send(text)} style={{
          background: 'none', border: 0, padding: 0, cursor: 'pointer', color: css(Holo.cyan, text.trim() ? 1 : 0.4), display: 'grid',
        }}><Icon name="paperplane.fill" size={15} /></button>
      </div>
      <div style={{ display: 'flex', alignItems: 'center', gap: 12, position: 'relative' }}>
        <MonoButton label={ko ? '파일 가져오기' : 'Import file'} icon="square.and.arrow.down" weight="medium" onClick={() => void studio({ op: 'import' })} />
        <MonoButton label={ko ? '파일로 내보내기' : 'Export as'} icon="shippingbox" weight="medium" onClick={() => setFormats((f) => !f)} />
        {formats && (
          <div className="holo-menu" style={{ position: 'absolute', top: 20, left: 110, zIndex: 30 }}>
            {(['zip', 'exe', 'app', 'html', 'sh'] as const).map((f) => (
              <button key={f} className="holo-menu-item" onClick={() => { setFormats(false); void studio({ op: 'deliver', format: f }); }}>.{f}</button>
            ))}
          </div>
        )}
        {view.busy && <Spinner />}
      </div>
      {view.delivery && (
        <MonoButton label={(ko ? '저장 / 보내기: ' : 'Save / send: ') + view.delivery} icon="square.and.arrow.up" color={Holo.amber} weight="medium"
          onClick={() => void studio({ op: 'reveal' })} />
      )}
      {view.shareLink && (
        <div style={{ display: 'flex', alignItems: 'center', gap: 10, padding: 8, borderRadius: 8, background: 'rgba(255,255,255,0.04)' }}>
          {view.shareQR && <img src={view.shareQR} alt="" width={64} height={64} style={{ imageRendering: 'pixelated', background: '#fff', borderRadius: 4 }} />}
          <div style={{ display: 'flex', flexDirection: 'column', gap: 3, minWidth: 0 }}>
            <span style={{ ...mono(10, 'regular'), color: css(Holo.ice, 0.7) }}>{ko ? '같은 Wi-Fi의 기기에서 열기' : 'Open on any device on this Wi-Fi'}</span>
            <MonoButton label={view.shareLink} onClick={() => void studio({ op: 'openLink' })} />
            <MonoButton label={ko ? '링크 복사' : 'Copy link'} icon="doc.on.doc" size={10} weight="medium" color={Holo.amber} onClick={() => void studio({ op: 'copyLink' })} />
          </div>
        </div>
      )}
      <div className="holo-scroll" style={{ flex: 1, minHeight: 0, overflowY: 'auto', display: 'flex', flexDirection: 'column', gap: 6 }}>
        {view.product && (
          <div style={{ ...mono(11, 'bold'), color: css(Holo.cyan) }}>{`${view.product.title} · ${view.product.kind} · v${view.product.version}`}</div>
        )}
        {view.requests.map((r) => {
          const st = STATUS[r.status] ?? STATUS.queued;
          return (
            <div key={r.id} style={{ padding: 8, borderRadius: 8, background: 'rgba(255,255,255,0.04)', display: 'flex', flexDirection: 'column', gap: 2 }}>
              <div style={{ display: 'flex', alignItems: 'flex-start', gap: 6 }}>
                <span style={{ color: css(st.color, st.alpha ?? 1), display: 'grid', paddingTop: 1 }}><Icon name={st.icon} size={11} /></span>
                <span style={{ ...mono(11, 'regular'), color: css(Holo.ice) }}>{r.text}</span>
              </div>
              {r.summary && <span style={{ ...mono(10, 'regular'), color: css(Holo.ice, 0.65) }}>{r.summary}</span>}
              {r.checks.map((c, i) => (
                <span key={i} style={{ ...mono(9, 'regular'), color: c.startsWith('✗') ? css(Holo.red) : css(Holo.green, 0.85) }}>{c}</span>
              ))}
            </div>
          );
        })}
        {!view.requests.length && (
          <span style={{ ...mono(10, 'regular'), color: css(Holo.ice, 0.55) }}>
            {ko ? '요청을 여러 개 쌓아 두면 순서대로 모두 적용합니다.' : 'Stack as many requests as you like; they are applied one after another.'}
          </span>
        )}
      </div>
    </div>
  );
}

// MARK: Terminal

const LINE_COLOR: Record<string, string> = { input: css(Holo.cyan), output: css(Holo.ice), error: css(Holo.red), info: css(Holo.amber) };

function Terminal({ view }: { view: StudioView }) {
  const [command, setCommand] = useState('');
  const end = useRef<HTMLDivElement>(null);
  useEffect(() => { end.current?.scrollIntoView({ block: 'end' }); }, [view.lines.length]);
  const run = (typed: string) => {
    setCommand('');
    if (typed.trim()) void studio({ op: 'run', line: typed });
  };
  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 6, flex: 1, minHeight: 0 }}>
      <div className="holo-scroll" style={{ flex: 1, minHeight: 0, overflowY: 'auto', padding: 8, borderRadius: 8, background: 'rgba(0,0,0,0.45)', userSelect: 'text' }}>
        {view.lines.map((l) => (
          <div key={l.id} style={{ ...mono(10, 'regular'), color: LINE_COLOR[l.kind], whiteSpace: 'pre-wrap', wordBreak: 'break-word', lineHeight: 1.35 }}>{l.text}</div>
        ))}
        <div ref={end} />
      </div>
      <div style={{ display: 'flex', alignItems: 'center', gap: 6, padding: 8, borderRadius: 8, background: 'rgba(255,255,255,0.05)' }}>
        <span style={{ ...mono(12, 'bold'), color: css(Holo.green) }}>$</span>
        <HudTextField id="terminal" value={command} onChange={setCommand} onSubmit={run} mono style={{ flex: 1, background: 'transparent', boxShadow: 'none' }}
          look={{ fontSize: 12, padX: 0, padY: 0 }} placeholder="help · ls · inspect game.gba · convert settings.ini json · pack exe" />
        {view.busy && <Spinner />}
      </div>
    </div>
  );
}

// MARK: Files

function fileIcon(p: string): string {
  const ext = p.includes('.') ? p.slice(p.lastIndexOf('.') + 1).toLowerCase() : '';
  if (['html', 'htm'].includes(ext)) return 'globe';
  if (['js', 'ts', 'py', 'swift', 'css', 'json'].includes(ext)) return 'chevron.left.forwardslash.chevron.right';
  if (['png', 'jpg', 'jpeg', 'gif', 'webp'].includes(ext)) return 'photo';
  if (['zip', 'gz', 'tar'].includes(ext)) return 'archivebox';
  if (['gba', 'gb', 'gbc', 'nes'].includes(ext)) return 'gamecontroller';
  if (['exe', 'app', 'sh'].includes(ext)) return 'shippingbox';
  return 'doc';
}

function Files({ view, ko, openPreview }: { view: StudioView; ko: boolean; openPreview: () => void }) {
  return (
    <div className="holo-scroll" style={{ flex: 1, minHeight: 0, overflowY: 'auto', padding: 6, display: 'flex', flexDirection: 'column', gap: 4 }}>
      {!view.files.length && <span style={{ ...mono(10, 'regular'), color: css(Holo.ice, 0.6) }}>{ko ? '파일이 없습니다. 가져오거나 만들어 보세요.' : 'No files yet. Import one or build something.'}</span>}
      {view.files.map((p) => (
        <button key={p} onClick={() => { void studio({ op: 'openFile', path: p }); if (/\.html?$/i.test(p)) openPreview(); }} style={{
          display: 'flex', alignItems: 'center', gap: 8, background: 'none', border: 0, padding: '2px 0', cursor: 'pointer', textAlign: 'left',
        }}>
          <span style={{ color: css(Holo.cyan, 0.8), display: 'grid' }}><Icon name={fileIcon(p)} size={11} /></span>
          <span style={{ ...mono(11, 'regular'), color: css(Holo.ice) }}>{p}</span>
        </button>
      ))}
    </div>
  );
}

// MARK: Preview

function Preview({ view, ko, covered }: { view: StudioView; ko: boolean; covered: boolean }) {
  const area = useRef<HTMLDivElement>(null);
  useEffect(() => {
    const el = area.current;
    if (!el || !view.preview) { window.kyora.studioPreviewRect(null); return; }
    const report = () => {
      if (covered) { window.kyora.studioPreviewRect(null); return; }
      const r = el.getBoundingClientRect();
      window.kyora.studioPreviewRect({ x: r.x, y: r.y, width: r.width, height: r.height });
    };
    const o = new ResizeObserver(report);
    o.observe(el);
    o.observe(document.body);
    report();
    const t = window.setInterval(report, 250);
    const stop = window.setTimeout(() => window.clearInterval(t), 1500);
    return () => { o.disconnect(); window.clearInterval(t); window.clearTimeout(stop); window.kyora.studioPreviewRect(null); };
  }, [view.preview, covered]);
  if (!view.preview) {
    return (
      <div style={{ flex: 1, display: 'grid', placeItems: 'center', ...mono(11, 'regular'), color: css(Holo.ice, 0.6), textAlign: 'center' }}>
        {ko ? '아직 미리 볼 웹 결과물이 없습니다. 요청 탭에서 만들어 보세요.' : 'Nothing to preview yet. Build something from the Requests tab.'}
      </div>
    );
  }
  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 6, flex: 1, minHeight: 0 }}>
      <div style={{ display: 'flex', alignItems: 'center' }}>
        <span style={{ ...mono(10, 'regular'), color: css(Holo.ice, 0.7) }}>{view.preview}</span>
        <span style={{ flex: 1 }} />
        <button aria-label={ko ? '새로 고침' : 'Reload'} onClick={() => void studio({ op: 'reloadPreview' })} style={{ background: 'none', border: 0, cursor: 'pointer', color: css(Holo.cyan), display: 'grid' }}>
          <Icon name="arrow.clockwise" size={13} />
        </button>
      </div>
      <div ref={area} style={{ flex: 1, minHeight: 120, borderRadius: 10, boxShadow: `inset 0 0 0 1px ${css(Holo.cyan, 0.3)}`, background: 'rgba(255,255,255,0.03)' }} />
    </div>
  );
}

export function StudioPanel() {
  const ko = useKyora((s) => s.currentLanguage === 'ko');
  const covered = useKyora((s) => s.showInputCheck);
  const [tab, setTab] = useState(0);
  const [view, setView] = useState<StudioView>(EMPTY);
  useEffect(() => {
    void studio({ op: 'state' }).then(setView);
    return window.kyora.onStudioState(setView);
  }, []);
  void isKorean;
  return (
    <PanelContainer title={ko ? '스튜디오' : 'Studio'} icon="hammer">
      <WorkspaceBar view={view} ko={ko} />
      <SegmentedPicker value={tab} onChange={setTab} options={[
        { value: 0, label: ko ? '요청' : 'Requests' }, { value: 1, label: ko ? '터미널' : 'Terminal' },
        { value: 2, label: ko ? '파일' : 'Files' }, { value: 3, label: ko ? '미리보기' : 'Preview' },
      ]} />
      {tab === 0 && <Requests view={view} ko={ko} />}
      {tab === 1 && <Terminal view={view} />}
      {tab === 2 && <Files view={view} ko={ko} openPreview={() => setTab(3)} />}
      {tab === 3 && <Preview view={view} ko={ko} covered={covered} />}
    </PanelContainer>
  );
}
