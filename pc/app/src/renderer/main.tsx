import { createRoot } from 'react-dom/client';
import { useEffect, useState } from 'react';
import type { CoreInfo } from '../shared/ipc';

function App() {
  const [info, setInfo] = useState<CoreInfo | null>(null);
  useEffect(() => {
    window.kyora.coreInfo().then((i) => {
      setInfo(i);
      requestAnimationFrame(() => window.kyora.rendererReady({ view: 'hud' }));
    });
  }, []);
  return (
    <div style={{ position: 'fixed', inset: 0, background: '#020611', color: '#B3F2FF', fontFamily: 'monospace', display: 'grid', placeItems: 'center' }}>
      <div style={{ textAlign: 'center', letterSpacing: '1.2px' }}>
        <div style={{ fontSize: 28, color: '#00E6FF' }}>K.Y.O.R.A</div>
        <div style={{ opacity: 0.7, marginTop: 12 }}>{info ? `CORE ${info.build} · PROTOCOL ${info.protocolVersion} · ${info.totalNeurons} NEURONS` : 'BOOTING…'}</div>
      </div>
    </div>
  );
}

createRoot(document.getElementById('root')!).render(<App />);
