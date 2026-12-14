// The video studio panel's link to main (Hologram/VideoPanel.swift's actions): a typed request (a
// change to the last video when it reads as one), the look chips, stop, choosing, saving, showing and
// deleting videos. The panel's state follows the studio at most about 20 times a second.
import { app, ipcMain, shell } from 'electron';
import fs from 'node:fs';
import path from 'node:path';
import { IPC } from '../../shared/ipc';
import type { VideoAction, VideoView } from '../../shared/video';
import type { JarvisController } from '../agent/JarvisController';
import { hangulRatio } from '../voice/VoiceActivityDetector';
import type { DesktopWindows } from '../windows/DesktopWindows';
import type { VideoStudio } from './VideoStudio';

/** A free name in `dir` for `name` ("x.mp4", "x (2).mp4", …). */
export function freeName(dir: string, name: string, exists: (p: string) => boolean = fs.existsSync): string {
  const ext = path.extname(name);
  const stem = name.slice(0, name.length - ext.length);
  let candidate = name;
  for (let n = 2; exists(path.join(dir, candidate)); n++) candidate = `${stem} (${n})${ext}`;
  return candidate;
}

export function serveVideo(c: JarvisController, studio: VideoStudio, desk: DesktopWindows) {
  let timer: NodeJS.Timeout | undefined;
  const push = () => {
    if (timer) return;
    timer = setTimeout(() => {
      timer = undefined;
      if (!desk.hud.isDestroyed()) desk.hud.webContents.send(IPC.videoState, studio.view());
    }, 50);
  };
  studio.onChange = push;
  void studio.loadHistory();

  ipcMain.handle(IPC.video, async (_e, a: VideoAction): Promise<VideoView> => {
    const ko = c.currentLanguage === 'ko';
    switch (a.kind) {
      case 'state': await studio.loadHistory(); break;
      case 'request': {
        const text = String(a.text ?? '').trim();
        if (!text) break;
        const korean = hangulRatio(text) > 0.3 || ko;
        const language = korean ? 'ko' : 'en';
        c.appendMessage('user', text, language);
        c.records.logMessage('user', text, language, null);
        const edit = studio.hasVideo && await studio.isEdit(text);
        const reply = edit ? await studio.refine(text, korean)
          : await studio.make(text, korean, a.style, a.source === 'procedural' ? null : a.source);
        c.appendMessage('assistant', reply, language);
        c.records.logMessage('assistant', reply, language, null);
        c.speech.speak(reply, language);
        break;
      }
      // With a video made, a new look remakes it (the panel asks only then).
      case 'restyle': if (studio.hasVideo && !studio.isWorking) await studio.restyle(a.style); break;
      case 'cancel': studio.cancel(); break;
      case 'select': await studio.select(a.id); break;
      case 'delete': studio.delete(a.id); break;
      case 'save': {
        // The iPad saved to Photos; on the PC a copy goes to the Videos folder (the Photos app shows it).
        const r = studio.history.find((h) => h.id === a.id);
        if (!r) break;
        try {
          const dir = app.getPath('videos');
          const name = freeName(dir, r.fileName);
          await fs.promises.copyFile(studio.file(r), path.join(dir, name));
          studio.note = ko ? `동영상 폴더에 저장했습니다 (${name}).` : `Saved to your Videos folder, sir (${name}).`;
        } catch (e) {
          studio.note = ko ? `저장하지 못했습니다: ${(e as Error).message}` : `It couldn't be saved: ${(e as Error).message}`;
        }
        push();
        break;
      }
      case 'downloadImages': void studio.downloadImages(); break;
      case 'reveal': {
        const r = studio.history.find((h) => h.id === a.id);
        if (r) shell.showItemInFolder(studio.file(r));
        break;
      }
    }
    return studio.view();
  });
}
