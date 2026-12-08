// Renderer entry. One page, several windows: `?view=hud` (the desktop HUD, which also runs the audio
// engine) and `?view=overlay` (the input overlay over the HUD's text field).
import '@fontsource/jetbrains-mono/400.css';
import '@fontsource/jetbrains-mono/500.css';
import '@fontsource/jetbrains-mono/600.css';
import '@fontsource/jetbrains-mono/700.css';
import '@fontsource/nunito/400.css';
import '@fontsource/nunito/600.css';
import '@fontsource/nunito/700.css';
import 'pretendard/dist/web/variable/pretendardvariable-dynamic-subset.css';
import './theme.css';
import { createRoot } from 'react-dom/client';
import { connect } from './store';
import { RootView } from './hud/RootView';
import { InputOverlay } from './overlay/InputOverlay';
import { startAudioEngine } from './audio/engine';

const view = new URLSearchParams(location.search).get('view') ?? 'hud';
const root = createRoot(document.getElementById('root')!);

async function boot() {
  if (view === 'overlay') {
    root.render(<InputOverlay />);
    window.kyora.rendererReady({ view });
    return;
  }
  await connect();
  root.render(<RootView />);
  // Fonts first, so the first frame already has the HUD's type.
  await document.fonts.ready.catch(() => undefined);
  requestAnimationFrame(() => requestAnimationFrame(() => window.kyora.rendererReady({ view })));
  startAudioEngine();
}

void boot();
