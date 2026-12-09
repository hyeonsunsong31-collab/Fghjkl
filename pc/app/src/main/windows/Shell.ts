// Kyora as a desktop resident: the tray icon and its menu, the global shortcuts, starting with
// Windows, and the second launch (which brings up the input instead of a second Kyora).
import { app, globalShortcut, Menu, Tray } from 'electron';
import type { ControllerState } from '../../shared/types';
import type { JarvisController } from '../agent/JarvisController';
import { isInstalled } from '../paths';
import { Log } from '../support/log';
import type { DesktopWindows } from './DesktopWindows';
import { trayIcon } from './icon';
import { linkIn, openLink } from './links';

export const SHORTCUTS = { input: 'Control+Alt+K', focus: 'Control+Alt+Space' } as const;

/** Starting with Windows: on by default once installed (the first run turns it on). */
export function startsWithWindows(): boolean {
  return app.getLoginItemSettings({ args: ['--autostart'] }).openAtLogin;
}

export function setStartsWithWindows(on: boolean) {
  app.setLoginItemSettings({ openAtLogin: on, args: ['--autostart'] });
  Log.app.info(`Start with Windows: ${on ? 'on' : 'off'}`);
}

export function installShell(c: JarvisController, desk: DesktopWindows): Tray {
  if (isInstalled && c.records.setting('autostartSet') !== '1') {
    setStartsWithWindows(true);
    c.records.setSetting('autostartSet', '1');
  }

  const tray = new Tray(trayIcon());
  const rebuild = () => {
    const ko = c.currentLanguage === 'ko';
    const awake = c.phase !== 'asleep';
    tray.setToolTip(ko ? `쿄라 — ${awake ? '깨어 있음' : '대기 중'}` : `Kyora — ${awake ? 'awake' : 'asleep'}`);
    tray.setContextMenu(Menu.buildFromTemplate([
      { label: ko ? '쿄라 깨우기' : 'Wake Kyora', enabled: !awake, click: () => c.wake('button') },
      { label: ko ? '입력창 열기' : 'Type to Kyora', accelerator: 'Ctrl+Alt+K', click: () => desk.openOverlay() },
      { label: ko ? '앞으로 가져오기' : 'Bring to front', accelerator: 'Ctrl+Alt+Space', click: () => { void desk.focusMode(true); } },
      { label: ko ? '대기 모드' : 'Go to sleep', enabled: awake, click: () => { void c.sleep(); } },
      { label: c.micMuted ? (ko ? '마이크 켜기' : 'Turn the microphone on') : (ko ? '마이크 끄기' : 'Turn the microphone off'), click: () => c.setMicMuted(!c.micMuted) },
      { type: 'separator' },
      { label: ko ? 'Windows 시작 시 실행' : 'Start with Windows', type: 'checkbox', checked: startsWithWindows(), click: (item) => setStartsWithWindows(item.checked) },
      { type: 'separator' },
      { label: ko ? '쿄라 종료' : 'Quit Kyora', click: () => app.quit() },
    ]));
  };
  rebuild();
  c.on('state', (patch: Partial<ControllerState>) => {
    if ('phase' in patch || 'micMuted' in patch || 'currentLanguage' in patch) rebuild();
  });
  tray.on('click', () => desk.openOverlay());
  tray.on('double-click', () => { void desk.focusMode(true); });

  const register = (accelerator: string, run: () => void) => {
    try {
      if (!globalShortcut.register(accelerator, run)) Log.app.error(`Shortcut ${accelerator} is taken by another app`);
    } catch (e: any) { Log.app.error(`Shortcut ${accelerator}: ${e?.message ?? e}`); }
  };
  register(SHORTCUTS.input, () => desk.openOverlay());
  register(SHORTCUTS.focus, () => { void desk.focusMode(desk.mode !== 'focus'); });

  // Starting Kyora again (the desktop shortcut, the Start menu) opens the input on the running one
  // (the installer's --quit is handled in main; a kyora:// link is followed).
  app.on('second-instance', (_e, argv) => {
    if (argv.includes('--quit') || argv.includes('--autostart')) return;
    // A kyora:// link (a shortcut, a script, the browser) does what it says.
    const link = linkIn(argv);
    if (link && openLink(link, c)) return;
    if (c.phase === 'asleep') c.wake('button', false);
    desk.openOverlay();
  });
  app.on('will-quit', () => globalShortcut.unregisterAll());
  return tray;
}
