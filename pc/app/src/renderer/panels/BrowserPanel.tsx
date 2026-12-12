// The browser panel (Hologram/Panels.swift BrowserPanel): back, forward, the address field (a site, or
// words to search for), reload and "summarise this page", the loading bar, and the agent's own page
// below, rounded and outlined. The page itself is a native view the main process lays over the area
// this panel keeps for it (and takes away whenever a sheet covers the HUD).
import { useEffect, useRef, useState } from 'react';
import type { BrowserState } from '../../shared/ipc';
import { Holo, css } from '../hud/holoTheme';
import { Icon } from '../hud/icons';
import { act, useKyora } from '../store';
import { HoloProgress, HudTextField, PanelContainer } from './common';

function NavButton({ icon, label, tint = Holo.cyan, onClick }: { icon: string; label: string; tint?: typeof Holo.cyan; onClick: () => void }) {
  return (
    <button className="holo-button" aria-label={label} title={label} onClick={onClick} style={{
      background: 'none', border: 0, padding: 0, cursor: 'pointer', color: css(tint), display: 'grid', placeItems: 'center', flex: 'none',
    }}><Icon name={icon} size={17} weight="regular" /></button>
  );
}

export function BrowserPanel() {
  const ko = useKyora((s) => s.currentLanguage === 'ko');
  const covered = useKyora((s) => s.showInputCheck);
  const [page, setPage] = useState<BrowserState>({ url: '', title: '', loading: false, progress: 0 });
  const [address, setAddress] = useState('');
  const area = useRef<HTMLDivElement>(null);

  // .onAppear { address = currentURL }, then the page's changes as they come.
  useEffect(() => {
    void window.kyora.browser({ op: 'state' }).then((s) => { setPage(s); setAddress(s.url); });
    return window.kyora.onBrowserState((s) => {
      setPage((old) => { if (s.url !== old.url) setAddress(s.url); return s; });
    });
  }, []);

  // Keep the page over the area while the panel is up (and away while a sheet covers the HUD).
  useEffect(() => {
    const el = area.current;
    if (!el) return;
    const report = () => {
      if (covered) { window.kyora.browserRect(null); return; }
      const r = el.getBoundingClientRect();
      window.kyora.browserRect({ x: r.x, y: r.y, width: r.width, height: r.height });
    };
    const o = new ResizeObserver(report);
    o.observe(el);
    o.observe(document.body);
    report();
    // The panel slides in: follow it until it settles.
    const t = window.setInterval(report, 250);
    const stop = window.setTimeout(() => window.clearInterval(t), 1500);
    return () => { o.disconnect(); window.clearInterval(t); window.clearTimeout(stop); window.kyora.browserRect(null); };
  }, [covered]);

  const go = (text: string) => void window.kyora.browser({ op: 'go', text }).then(setPage);
  return (
    <PanelContainer title={page.title || 'Browser'} icon="globe">
      <div style={{ display: 'flex', alignItems: 'center', gap: 8, flexShrink: 0 }}>
        <NavButton icon="chevron.left" label={ko ? '뒤로' : 'Back'} onClick={() => void window.kyora.browser({ op: 'back' })} />
        <NavButton icon="chevron.right" label={ko ? '앞으로' : 'Forward'} onClick={() => void window.kyora.browser({ op: 'forward' })} />
        <HudTextField id="browser-address" value={address} onChange={setAddress} onSubmit={go} placeholder="https:// · search" style={{ flex: 1 }} />
        <NavButton icon="arrow.clockwise" label={ko ? '새로 고침' : 'Reload'} onClick={() => void window.kyora.browser({ op: 'reload' })} />
        <NavButton icon="text.badge.star" label={ko ? '이 페이지 요약' : 'Summarise this page'} tint={Holo.amber}
          onClick={() => void act('submit', ko ? '이 페이지 요약해줘' : 'Summarise this page', 'button')} />
      </div>
      {page.loading && <HoloProgress value={page.progress} />}
      <div ref={area} style={{
        flex: 1, minHeight: 120, borderRadius: 10, boxShadow: `inset 0 0 0 1px ${css(Holo.cyan, 0.3)}`,
        background: 'rgba(255,255,255,0.03)', display: 'grid', placeItems: 'center',
      }}>
        {!page.url && <span style={{ fontFamily: 'var(--font-mono)', fontSize: 11, color: css(Holo.ice, 0.5) }}>{ko ? '주소나 검색어를 입력하십시오' : 'Type an address or a search'}</span>}
      </div>
    </PanelContainer>
  );
}
