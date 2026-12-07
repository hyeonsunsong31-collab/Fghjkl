// Kyora main process.
import { app, BrowserWindow, ipcMain } from 'electron';
import path from 'node:path';
import { KyoraCore } from './core/KyoraCore';
import { coreExe } from './paths';
import { IPC, type CoreInfo } from '../shared/ipc';

const smoke = process.argv.includes('--smoke');
const version = process.env.KYORA_VERSION ?? '0';

if (!app.requestSingleInstanceLock()) {
  app.quit();
} else {
  app.whenReady().then(start).catch((e) => {
    console.error('Kyora failed to start:', e);
    app.exit(1);
  });
}

async function start() {
  const core = new KyoraCore(coreExe(), { restart: !smoke, log: (l) => console.error(`[core] ${l}`) });
  const ready = await withTimeout(core.start(), 20_000, `kyora-core did not start (${coreExe()})`);
  const sys = await core.call<{ build: string; protocolVersion: number; totalNeurons: string }>('sys.info');
  const info: CoreInfo = { ...sys, appVersion: version, platform: process.platform };
  ipcMain.handle(IPC.coreInfo, () => info);

  const win = new BrowserWindow({
    width: 1280,
    height: 800,
    show: !smoke,
    backgroundColor: '#020611',
    title: 'Kyora',
    webPreferences: {
      preload: path.join(__dirname, 'preload.cjs'),
      contextIsolation: true,
      sandbox: true,
      nodeIntegration: false,
    },
  });

  if (smoke) {
    ipcMain.once(IPC.rendererReady, async (_e, r: { view: string }) => {
      const pong = await core.call<{ pong: boolean }>('sys.ping');
      console.log(JSON.stringify({ smoke: 'ok', core: ready.build, protocol: ready.protocolVersion, view: r.view, pong: pong.pong, electron: process.versions.electron }));
      await core.stop();
      app.exit(0);
    });
    setTimeout(() => { console.error('smoke: renderer never reported ready'); app.exit(2); }, 30_000);
  }

  await win.loadFile(path.join(__dirname, 'renderer', 'index.html'));
  app.on('before-quit', () => { void core.stop(); });
}

function withTimeout<T>(p: Promise<T>, ms: number, message: string): Promise<T> {
  return Promise.race([p, new Promise<T>((_, reject) => setTimeout(() => reject(new Error(message)), ms))]);
}
