// The studio panel's side in the main process (StudioPanel.swift's bindings): its view of the studio,
// its actions, and the live preview — the product's page in its own sandboxed view inside the HUD,
// where the panel leaves room for it (as the browser panel's page), on the studio's own session.
import { clipboard, dialog, ipcMain, shell, WebContentsView, type BrowserWindow, type Rectangle } from 'electron';
import path from 'node:path';
import QRCode from 'qrcode';
import { IPC, type StudioRequest, type StudioView } from '../../shared/ipc';
import type { JarvisController } from '../agent/JarvisController';
import type { DesktopWindows } from '../windows/DesktopWindows';
import { studioSession } from './PageProbe';
import { quote } from './StudioController';

export function serveStudio(c: JarvisController, desk: DesktopWindows) {
  const studio = c.studio;
  let qrFor = '';
  let qr: string | null = null;
  let view: WebContentsView | null = null;
  let attachedTo: BrowserWindow | null = null;
  let bounds: Rectangle | null = null;
  let loaded = { file: '', reload: -1 };

  const state = (): StudioView => {
    const ws = studio.active;
    if (studio.shareLink && studio.shareLink !== qrFor) {
      qrFor = studio.shareLink;
      void QRCode.toDataURL(qrFor, { errorCorrectionLevel: 'M', margin: 1, scale: 6 }).then((url) => { qr = url; push(); }).catch(() => { qr = null; });
    }
    return {
      workspaces: studio.workspaces.map((w) => ({ id: w.id, name: w.name, pending: w.requests.filter((r) => r.status === 'queued' || r.status === 'running').length })),
      activeID: studio.activeID,
      product: ws?.product ? { title: ws.product.title, kind: ws.product.kind, version: ws.versions.length ? ws.versions[ws.versions.length - 1].number : 0 } : null,
      requests: [...(ws?.requests ?? [])].reverse().slice(0, 40).map((r) => ({ id: r.id, text: r.text, status: r.status, summary: r.summary ?? null, checks: r.checks.slice(0, 8) })),
      lines: studio.lines,
      files: studio.files,
      busy: studio.busy,
      preview: studio.previewFile ? path.basename(studio.previewFile) : null,
      previewReload: studio.previewReload,
      shareLink: studio.shareLink,
      shareQR: studio.shareLink === qrFor ? qr : null,
      delivery: studio.delivery?.title ?? null,
      agentAvailable: studio.agent.isAvailable,
    };
  };

  // Changes reach the panel at most about 20 times a second (the terminal can be busy).
  let timer: NodeJS.Timeout | undefined;
  const push = () => {
    if (timer) return;
    timer = setTimeout(() => {
      timer = undefined;
      if (!desk.hud.isDestroyed()) desk.hud.webContents.send(IPC.studioState, state());
      loadPreview();
    }, 50);
  };
  studio.onChange = push;

  /** The preview shows the product's page, reloaded when it changes. */
  const loadPreview = () => {
    if (!view || !studio.previewFile) return;
    if (loaded.file === studio.previewFile && loaded.reload === studio.previewReload) return;
    loaded = { file: studio.previewFile, reload: studio.previewReload };
    void view.webContents.loadFile(studio.previewFile).catch(() => undefined);
  };

  const ensureView = () => {
    if (view) return view;
    view = new WebContentsView({ webPreferences: { sandbox: true, contextIsolation: true, nodeIntegration: false, session: studioSession(), spellcheck: false } });
    view.webContents.setWindowOpenHandler(({ url }) => { if (/^https?:/i.test(url)) void shell.openExternal(url); return { action: 'deny' }; });
    view.setBackgroundColor('#00000000');
    loaded = { file: '', reload: -1 };
    return view;
  };

  ipcMain.handle(IPC.studio, async (_e, r: StudioRequest): Promise<StudioView> => {
    const ko = c.currentLanguage === 'ko';
    switch (r?.op) {
      case 'state': await studio.refresh(); break;
      case 'request': {
        const text = String(r.text ?? '').trim();
        if (text) studio.request(text, (text.match(/[가-힣]/g)?.length ?? 0) / Math.max(1, text.replace(/\s/g, '').length) > 0.3);
        break;
      }
      case 'run': void studio.run(String(r.line ?? '')); break;
      case 'select': await studio.select(String(r.id)); break;
      case 'new': await studio.newWorkspace(); break;
      case 'rename': await studio.rename(String(r.id), String(r.name ?? '')); break;
      case 'delete': await studio.delete(String(r.id)); break;
      case 'deliver': await studio.deliver(r.format); break;
      case 'import': {
        const picked = await dialog.showOpenDialog(desk.hud, { title: ko ? '스튜디오로 가져올 파일' : 'A file for the studio', properties: ['openFile'] });
        if (!picked.canceled && picked.filePaths[0]) await studio.importFile(picked.filePaths[0]);
        break;
      }
      case 'reveal': studio.revealDelivery(); break;
      case 'reloadPreview': studio.previewReload++; push(); break;
      case 'copyLink': if (studio.shareLink) clipboard.writeText(studio.shareLink); break;
      case 'openLink': if (studio.shareLink) void shell.openExternal(studio.shareLink); break;
      case 'openFile': {
        const p = String(r.path ?? '');
        if (/\.html?$/i.test(p)) void studio.run(`preview ${quote(p)}`);
        else void studio.run(`file ${quote(p)}`);
        break;
      }
      default: break;
    }
    return state();
  });

  ipcMain.on(IPC.studioPreviewRect, (_e, rect: { x: number; y: number; width: number; height: number } | null) => {
    const hud = desk.hud;
    if (!rect || rect.width < 2 || rect.height < 2 || hud.isDestroyed()) {
      if (view && attachedTo && !attachedTo.isDestroyed()) attachedTo.contentView.removeChildView(view);
      attachedTo = null;
      bounds = null;
      return;
    }
    const v = ensureView();
    const z = desk.scale;
    bounds = { x: Math.round(rect.x * z), y: Math.round(rect.y * z), width: Math.round(rect.width * z), height: Math.round(rect.height * z) };
    if (attachedTo !== hud) {
      if (attachedTo && !attachedTo.isDestroyed()) attachedTo.contentView.removeChildView(v);
      hud.contentView.addChildView(v);
      attachedTo = hud;
      v.setBorderRadius?.(Math.round(10 * z));
    }
    v.setBounds(bounds);
    loadPreview();
  });

  // The desktop's clicks reach the preview like the rest of the HUD.
  const others = desk.childViews;
  desk.childViews = () => [...others(), ...(view && attachedTo && bounds && !attachedTo.isDestroyed() ? [{ contents: view.webContents, bounds }] : [])];
}
