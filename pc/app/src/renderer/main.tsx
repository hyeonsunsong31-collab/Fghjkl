// Renderer entry. One page, several windows: `?view=hud` (the desktop HUD, which also runs the audio
// engine), `?view=overlay` (the input overlay over the HUD's text field), `?view=orb` / `?view=tile`
// (the wake button and the hologram tile that float over other apps), `?view=space` (the 3D
// projection that floats above other apps), `?view=vision` (the camera's hidden window) and
// `?view=video` (the video studio's hidden window, where frames are drawn and encoded).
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

const view = new URLSearchParams(location.search).get('view') ?? 'hud';
const root = createRoot(document.getElementById('root')!);

// Each window loads only what it shows: the small floating windows and the input overlay do not
// carry the 3D space (three.js) or the camera's hand model, so they are up at once.
async function boot() {
  if (view === 'overlay') {
    const { InputOverlay } = await import('./overlay/InputOverlay');
    root.render(<InputOverlay />);
    window.kyora.rendererReady({ view });
    return;
  }
  if (view === 'vision') {
    // The camera's hidden window: no HUD state, no React.
    const { startVisionPage } = await import('./vision/VisionPage');
    startVisionPage();
    return;
  }
  if (view === 'video') {
    // The video studio's hidden window: draws, encodes and samples the frames.
    const { startVideoPage } = await import('./video/VideoPage');
    startVideoPage();
    return;
  }
  await connect();
  if (view === 'orb' || view === 'tile') {
    const { FloatingOrb, FloatingTile } = await import('./floating/Floating');
    root.render(view === 'orb' ? <FloatingOrb /> : <FloatingTile />);
    return;
  }
  if (view === 'space') {
    const { ProjectionPage } = await import('./space/SpaceView');
    root.render(<ProjectionPage />);
    return;
  }
  const [{ RootView }, { startAudioEngine }] = await Promise.all([import('./hud/RootView'), import('./audio/engine')]);
  root.render(<RootView />);
  // Fonts first, so the first frame already has the HUD's type.
  await document.fonts.ready.catch(() => undefined);
  requestAnimationFrame(() => requestAnimationFrame(() => window.kyora.rendererReady({ view })));
  startAudioEngine();
}

void boot();
