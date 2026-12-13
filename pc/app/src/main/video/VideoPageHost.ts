// The video studio's hidden page (renderer/video/VideoPage.ts): a window nobody sees, where frames are
// drawn on a canvas and encoded by WebCodecs. It opens for a video and closes two minutes after the
// last one, like the camera's page.
import { BrowserWindow, ipcMain } from 'electron';
import { IPC } from '../../shared/ipc';
import type { VideoPageCommand, VideoPageEvent } from '../../shared/video';
import { Log } from '../support/log';

export interface PageOptions { preload: string; page: string; webPreferences: Electron.WebPreferences }

export class VideoPageHost {
  private win?: BrowserWindow;
  private ready?: Promise<void>;
  private resolveReady?: () => void;
  private idleTimer?: NodeJS.Timeout;
  private listeners = new Set<(e: VideoPageEvent) => void>();
  private pictureReplies = new Map<number, (e: Extract<VideoPageEvent, { kind: 'picture' }>) => void>();
  private nextPicture = 1;
  /** Why the page went away, for the job that was using it. */
  onGone?: (reason: string) => void;
  /** Whether the page can draw the 3D styles on the GPU (WebGL2); null until it has said. */
  webgl2: boolean | null = null;

  constructor(private readonly options: () => PageOptions) {
    ipcMain.on(IPC.videoEvent, (e, event: VideoPageEvent) => {
      if (!this.win || this.win.isDestroyed() || e.sender !== this.win.webContents) return;
      if (event.kind === 'ready') { this.webgl2 = event.webgl2; this.resolveReady?.(); return; }
      if (event.kind === 'picture') {
        this.pictureReplies.get(event.id)?.(event);
        this.pictureReplies.delete(event.id);
        return;
      }
      for (const l of this.listeners) l(event);
    });
  }

  /** The page, opened if needed (resolves once it listens). */
  open(): Promise<void> {
    clearTimeout(this.idleTimer);
    if (this.win && !this.win.isDestroyed() && this.ready) return this.ready;
    const { preload, page, webPreferences } = this.options();
    const w = new BrowserWindow({
      show: false, width: 640, height: 360, frame: false, skipTaskbar: true, focusable: false, title: 'Kyora video',
      webPreferences: { ...webPreferences, preload, backgroundThrottling: false },
    });
    w.webContents.setWindowOpenHandler(() => ({ action: 'deny' }));
    w.webContents.on('will-navigate', (e) => e.preventDefault());
    w.webContents.on('console-message', (e) => {
      const line = (e as unknown as { message?: string }).message;
      if (line && /error|encoder|video/i.test(line)) Log.tools.info(`Video page: ${line}`);
    });
    this.ready = new Promise<void>((resolve) => { this.resolveReady = resolve; });
    const gone = (reason: string) => {
      if (this.win !== w) return;
      this.win = undefined;
      this.ready = undefined;
      for (const [id, reply] of this.pictureReplies) reply({ kind: 'picture', id, ok: false, width: 0, height: 0 });
      this.pictureReplies.clear();
      this.onGone?.(reason);
    };
    w.on('closed', () => gone('the video page closed'));
    w.webContents.on('render-process-gone', (_e, details) => {
      Log.tools.error(`Video page stopped (${details.reason})`);
      gone(`the video page stopped (${details.reason})`);
      if (!w.isDestroyed()) w.destroy();
    });
    void w.loadFile(page, { query: { view: 'video' } });
    this.win = w;
    return this.ready;
  }

  get isOpen(): boolean { return !!this.win && !this.win.isDestroyed(); }

  send(command: VideoPageCommand) {
    if (this.win && !this.win.isDestroyed()) this.win.webContents.send(IPC.videoCommand, command);
  }

  listen(fn: (e: VideoPageEvent) => void): () => void {
    this.listeners.add(fn);
    return () => this.listeners.delete(fn);
  }

  /** A downloaded picture decoded on the page and kept there as shot `shot`: its size, or null. */
  async picture(shot: number, bytes: Uint8Array, maxPixels: number): Promise<{ width: number; height: number } | null> {
    await this.open();
    const id = this.nextPicture++;
    const reply = new Promise<Extract<VideoPageEvent, { kind: 'picture' }>>((resolve) => {
      this.pictureReplies.set(id, resolve);
      setTimeout(() => { if (this.pictureReplies.delete(id)) resolve({ kind: 'picture', id, ok: false, width: 0, height: 0 }); }, 30_000);
    });
    this.send({ kind: 'picture', id, shot, bytes, maxPixels });
    const r = await reply;
    return r.ok ? { width: r.width, height: r.height } : null;
  }

  /** Closes the page two minutes after the last video (it opens again in a second). */
  idle() {
    clearTimeout(this.idleTimer);
    this.idleTimer = setTimeout(() => this.close(), 120_000);
  }

  close() {
    clearTimeout(this.idleTimer);
    const w = this.win;
    this.win = undefined;
    this.ready = undefined;
    if (w && !w.isDestroyed()) w.destroy();
  }
}
