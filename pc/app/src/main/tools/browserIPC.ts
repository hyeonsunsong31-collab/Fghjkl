// The browser panel (Hologram/Panels.swift BrowserPanel + AgentBrowserView): the web agent's own page,
// shown inside the HUD where the panel leaves room for it, with back, forward, reload, an address
// field that opens a site or searches, and "summarise this page". While the HUD sits in the desktop
// the page gets the desktop's clicks like the rest of the HUD; typing into a site needs Kyora in front
// (Ctrl+Alt+Space), as any panel with a lot to do.
import { ipcMain, type BrowserWindow, type Rectangle } from 'electron';
import { IPC, type BrowserRequest, type BrowserState } from '../../shared/ipc';
import type { JarvisController } from '../agent/JarvisController';
import type { DesktopWindows } from '../windows/DesktopWindows';

/** What the address field holds: a site (it has a dot and no space) or words to search for. */
export function addressTarget(text: string): { url: string } | { search: string } | null {
  const t = text.trim();
  if (!t) return null;
  if (t.includes('.') && !/\s/.test(t)) return { url: /^https?:\/\//i.test(t) ? t : 'https://' + t };
  return { search: t };
}

export function serveBrowser(c: JarvisController, desk: DesktopWindows) {
  const web = c.web;
  let attachedTo: BrowserWindow | null = null;
  let bounds: Rectangle | null = null;
  const state = (): BrowserState => ({ url: web.currentURL, title: web.title, loading: web.isLoading, progress: web.progress });
  web.on('changed', () => { if (!desk.hud.isDestroyed()) desk.hud.webContents.send(IPC.browserState, state()); });

  ipcMain.handle(IPC.browser, async (_e, r: BrowserRequest) => {
    switch (r?.op) {
      case 'go': {
        const target = addressTarget(String(r.text ?? ''));
        if (target && 'url' in target) void web.load(target.url);
        else if (target) void web.search(target.search);
        break;
      }
      case 'back': web.goBack(); break;
      case 'forward': web.goForward(); break;
      case 'reload': web.reload(); break;
      default: break;
    }
    return state();
  });

  ipcMain.on(IPC.browserRect, (_e, rect: { x: number; y: number; width: number; height: number } | null) => {
    const view = web.webView;
    const hud = desk.hud;
    if (!rect || rect.width < 2 || rect.height < 2 || hud.isDestroyed()) {
      if (attachedTo && !attachedTo.isDestroyed()) attachedTo.contentView.removeChildView(view);
      attachedTo = null;
      bounds = null;
      return;
    }
    const z = desk.scale;
    bounds = { x: Math.round(rect.x * z), y: Math.round(rect.y * z), width: Math.round(rect.width * z), height: Math.round(rect.height * z) };
    if (attachedTo !== hud) {
      if (attachedTo && !attachedTo.isDestroyed()) attachedTo.contentView.removeChildView(view);
      hud.contentView.addChildView(view);
      attachedTo = hud;
      view.setBorderRadius?.(Math.round(10 * z));
    }
    view.setBounds(bounds);
  });

  desk.childViews = () => (attachedTo && bounds && !attachedTo.isDestroyed() ? [{ contents: web.webContents, bounds }] : []);
}
