// Executes grammar commands directly, with no language model: the instant path
// (Agent/FastCommandExecutor.swift). Every intent, string and default value as in the original;
// the device functions are Windows' (see tools/).
import type { JarvisController } from './JarvisController';
import type { Command, DetectedLanguage } from '../../shared/types';
import { DeviceControls } from '../tools/DeviceControls';
import { AppCatalog } from '../tools/AppCatalog';
import { ShortcutsBridge } from '../tools/ShortcutsBridge';
import { URLOpener } from '../tools/URLOpener';
import { SelfCheck } from '../support/SelfCheck';
import { Features } from '../support/Features';
import { Log } from '../support/log';

/** Result of executing one built-in command. */
export interface CommandOutcome {
  success: boolean;
  /** Extra information for the reply (e.g. the battery level), or the failure cause. */
  detail?: string;
  /** Files written (absolute paths). */
  artifacts?: string[];
  /** Replace the persona confirmation with this text. */
  spokenOverride?: string | null;
}

const ok = (detail = '', extra: Partial<CommandOutcome> = {}): CommandOutcome => ({ success: true, detail, ...extra });
const fail = (detail: string, extra: Partial<CommandOutcome> = {}): CommandOutcome => ({ success: false, detail, ...extra });
const num = (s: string | undefined, fallback: number) => { const v = Number(s); return s != null && s !== '' && Number.isFinite(v) ? v : fallback; };
const int = (s: string | undefined, fallback: number) => { const v = parseInt(s ?? '', 10); return Number.isFinite(v) ? v : fallback; };
const optNum = (s: string | undefined) => { if (s == null || s === '') return null; const v = Number(s); return Number.isFinite(v) ? v : null; };
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

export class FastCommandExecutor {
  constructor(private readonly c: JarvisController) {}

  /** "What do you see?", "read this", "how many fingers?", "what's on my screen?". */
  private async describeScene(p: Record<string, string>, ko: boolean): Promise<CommandOutcome> {
    const c = this.c;
    const focus = p.focus ?? 'what';
    const target = p.target ?? 'auto';
    const screen = target === 'screen' || (target === 'auto' && c.screenShare.isSharing && !c.vision.isOn);
    const summary = screen ? await c.screenShare.describeNow() : await c.vision.describeNow();
    if (!summary) return fail(c.vision.whyNotOn(ko));
    let reply: string;
    switch (focus) {
      case 'text': reply = await summary.readOut(ko); break;
      case 'fingers': reply = await summary.fingerAnswer(ko); break;
      case 'color': reply = await summary.colorAnswer(ko); break;
      default: reply = await summary.sentence(ko);
    }
    const code = summary.barcodes[0];
    if (code && /^https?:\/\//i.test(code)) c.offerLink(code, ko ? 'QR 링크 열기' : 'Open the QR link');
    Log.agent.info(`Vision: described the ${screen ? 'screen' : 'camera'} (${focus})`);
    return ok(reply, { spokenOverride: reply });
  }

  async execute(command: Command, language: DetectedLanguage, runID: string | null | undefined): Promise<CommandOutcome> {
    const c = this.c;
    const p = command.parameters;
    const ko = language === 'ko';
    // A feature this PC build does not have yet says so (support/Features.ts).
    const missing = Features.missing(c, command.intent, ko);
    if (missing) return fail(missing);
    switch (command.intent) {
      // Assistant ---------------------------------------------------------------------------------
      case 'wake': c.wake('text', false); return ok();
      case 'sleep': await c.sleep(); return ok();
      case 'stopSpeaking': {
        c.speech.stop();
        // "Stop" / "그만" while a song plays and Kyora was not talking means the music.
        const bargeIn = (Date.now() - c.lastSpeechInterruption) / 1000 < 2;
        if (!bargeIn && c.music.isPlaying) await c.music.pause();
        return ok();
      }
      case 'muteMic': c.setMicMuted(true); return ok();
      case 'unmuteMic': c.setMicMuted(false); return ok();
      case 'muteVoice': c.setVoiceMuted(true); return ok();
      case 'unmuteVoice': c.setVoiceMuted(false); return ok();
      case 'help': c.showPanel('help'); return ok();
      case 'showHistory': c.showPanel('history'); return ok();
      case 'showBrain': c.showPanel('brain'); return ok();
      case 'openSettings': c.showPanel('settings'); return ok();
      case 'resumeTask': {
        const resumed = await c.resumeInterruptedWorkflow();
        return { success: resumed, detail: resumed ? '' : (ko ? '재개할 작업이 없습니다.' : 'There is no interrupted task to resume.') };
      }
      case 'cancelTask':
        c.cancelCurrentTurn();
        c.pendingConfirmation = null;
        return ok();
      case 'deepThinkOn':
        if (!c.deepThink.installed) {
          c.showPanel('settings');
          return fail(ko ? '심층 사고 모델이 아직 설치되지 않았습니다. 설정에서 내려받아 주십시오.' : "The Deep-Think model isn't installed yet; you can download it in Settings.");
        }
        c.deepThinkEnabled = true;
        return ok();
      case 'deepThinkOff': c.deepThinkEnabled = false; return ok();
      case 'setVoice': if (p.voice) c.setEnglishVoice('bf_' + p.voice); return ok();
      case 'speakFaster': await c.adjustSpeechRate(true); return ok();
      case 'speakSlower': await c.adjustSpeechRate(false); return ok();
      case 'setLanguage':
        c.setLanguageMode(p.language === 'ko' ? 'korean' : p.language === 'en' ? 'english' : 'auto');
        return ok();

      // 3D space ----------------------------------------------------------------------------------
      case 'open3D': c.setSpaceOpen(true); return ok();
      case 'close3D': c.setSpaceOpen(false); return ok();
      case 'handTrackingOn': {
        c.setSpaceOpen(true);
        await c.setHandTracking(true);
        const running = c.hands.isRunning;
        return { success: running, detail: running ? '' : c.hands.status };
      }
      case 'handTrackingOff': await c.setHandTracking(false); return ok();
      case 'createObject': {
        c.setSpaceOpen(true);
        const made = await c.scene.create(p.shape ?? 'cube', p.color ?? null, int(p.count, 1), num(p.size, 1), p.content ?? null);
        return { success: made.length > 0 };
      }
      case 'generateModel': return this.design(p.request ?? p.description ?? 'sculpture', p.description ?? null, language);
      case 'refineModel': return this.refine(p.request ?? command.text, language);
      case 'setRenderStyle':
        c.setSpaceOpen(true);
        await c.scene.setRenderStyle(p.style === 'hologram' ? 'hologram' : 'solid');
        return ok();
      case 'cloneObject': {
        const made = await c.scene.clone(p, int(p.count, 1));
        return made.length ? ok() : fail(noTarget(ko));
      }
      case 'deleteObject': return (await c.scene.delete(p)) > 0 ? ok() : fail(noTarget(ko));
      case 'clearScene': await c.scene.clear(); return ok();
      case 'selectObject': return (await c.scene.select(p)) ? ok() : fail(noTarget(ko));
      case 'moveObject': return (await c.scene.move(p, p.direction ?? 'right', num(p.amount, 0.2))) ? ok() : fail(noTarget(ko));
      case 'scaleObject': return (await c.scene.scale(p, num(p.factor, 1.5))) ? ok() : fail(noTarget(ko));
      case 'rotateObject': return (await c.scene.rotate(p, num(p.degrees, 45), p.axis ?? 'y')) ? ok() : fail(noTarget(ko));
      case 'colorObject': return (await c.scene.recolor(p, p.color ?? 'cyan')) ? ok() : fail(noTarget(ko));
      case 'undo': return (await c.scene.undo()) ? ok() : fail(ko ? '되돌릴 작업이 없습니다.' : 'There is nothing to undo.');
      case 'redo': return (await c.scene.redo()) ? ok() : fail(ko ? '다시 실행할 작업이 없습니다.' : 'There is nothing to redo.');
      case 'exportModel': {
        if (c.scene.objectCount === 0) return fail(ko ? '내보낼 오브젝트가 없습니다.' : 'The workspace is empty; there is nothing to export.');
        const files = await c.scene.export();
        for (const f of files) c.records.registerArtifact(f, runID ?? null, `3D model export (${f.split('.').pop()})`);
        return { success: files.length > 0, detail: files.map((f) => f.split(/[\\/]/).pop()).join(', '), artifacts: files };
      }
      case 'saveWallpaper': {
        c.setSpaceOpen(true);
        await sleep(400);
        const result = await c.scene.saveWallpaper(runID ?? null);
        if (result === null) return fail(ko ? '3D 공간을 캡처하지 못했습니다.' : "I couldn't capture the workspace.");
        if (result instanceof Error) return fail(result.message);
        return ok('', { artifacts: result ? [result] : [] });
      }
      case 'resetCamera': c.scene.resetCamera(); return ok();

      // Music & web -------------------------------------------------------------------------------
      case 'playMusic': {
        const q = p.query;
        const lower = (q ?? '').toLowerCase();
        const fromLibrary = lower.includes('my library') || lower.includes('보관함');
        const [played, detail] = fromLibrary
          ? await c.music.playFromLibrary((q ?? '').replaceAll('my library', '').replaceAll('보관함', ''))
          : await c.music.play(q ?? null);
        return { success: played, detail: played ? '' : detail };
      }
      case 'pauseMusic': await c.music.pause(); return ok();
      case 'resumeMusic': { const [r, d] = await c.music.resume(); return { success: r, detail: r ? '' : d }; }
      case 'stopMusic': await c.music.stop(); return ok();
      case 'nextTrack': { const [r, d] = await c.music.next(); return { success: r, detail: r ? '' : d }; }
      case 'openStudio': c.showPanel('studio'); return ok();

      // Vision ----------------------------------------------------------------------------------------
      case 'cameraOn': return (await c.vision.start()) ? ok() : fail(c.vision.whyNotOn(ko));
      case 'cameraOff': c.vision.stop(); return ok();
      case 'switchCamera': {
        const [switched, message] = await c.vision.switchCamera(p.position ?? null, c.handTrackingEnabled, ko);
        return { success: switched, detail: message, spokenOverride: switched ? message : null };
      }
      case 'screenShareOn': {
        const message = await c.screenShare.start(ko);
        return ok(message, { spokenOverride: message });
      }
      case 'screenShareOff': c.screenShare.stop(); return ok();
      case 'describeScene': return this.describeScene(p, ko);
      case 'selfCheck': {
        const report = await SelfCheck.run(c, ko);
        // The full list is shown; only the summary is spoken.
        c.appendMessage('assistant', report.text, language);
        c.records.logMessage('assistant', report.text, language, runID ?? null);
        // "Input check" / "입력 점검" / "마이크 점검": the live input check opens too.
        const asked = command.text.toLowerCase();
        if (['input', 'microphone', ' mic', '입력', '마이크'].some((w) => asked.includes(w))) c.showInputCheck = true;
        return ok(report.text, { spokenOverride: report.spoken });
      }
      case 'makeVideo': {
        c.showPanel('video');
        const reply = await c.video.make(p.request ?? command.text, ko);
        return ok(reply, { spokenOverride: reply });
      }
      case 'refineVideo': {
        c.showPanel('video');
        const reply = await c.video.refine(p.request ?? command.text, ko);
        return ok(reply, { spokenOverride: reply });
      }
      case 'openVideoStudio': c.showPanel('video'); return ok();
      case 'buildProgram':
        c.showPanel('studio');
        c.studio.request(p.request ?? command.text, ko);
        return ok();
      case 'openBrowser':
        c.showPanel('browser');
        if (!c.web.currentURL) await c.web.load('https://duckduckgo.com');
        return ok();
      case 'webSearch': {
        c.showPanel('browser');
        const results = await c.web.search(p.query ?? '');
        if (!results.length) return fail(ko ? '검색 결과를 가져오지 못했습니다. 인터넷 연결을 확인해 주십시오.' : "I couldn't fetch results; please check the internet connection.");
        const top = results.slice(0, 3).map((r) => r.title).join(ko ? ', ' : '; ');
        return ok(top, { spokenOverride: ko ? `검색 결과 상위 항목은 ${top}입니다.` : `The top results are: ${top}, sir.` });
      }
      case 'openURL':
        c.showPanel('browser');
        if (p.url) await c.web.load(p.url);
        return ok();

      // Device ----------------------------------------------------------------------------------------
      case 'openApp': {
        const r = await AppCatalog.open(p.app ?? '', ko);
        switch (r.kind) {
          case 'opened': return ok(r.name);
          case 'web':
            c.offerLink(URLOpener.lastRefused, ko ? `${r.name} 앱 열기` : `Open the ${r.name} app`);
            c.showPanel('browser');
            await c.web.load(r.site);
            return ok(r.name, {
              spokenOverride: ko ? `이 PC에 ${r.name} 앱이 설치되어 있지 않아, 제 브라우저에서 ${r.name} 웹사이트를 열었습니다.`
                : `${r.name} isn't installed on this PC, so I've opened ${r.name} on the web in my browser, sir.`,
            });
          case 'failed':
            c.offerLink(URLOpener.lastRefused, ko ? '클릭하여 열기' : 'Click to open');
            return fail(r.message);
        }
        return fail('');
      }
      case 'flashlightOn': case 'flashlightOff': {
        const [done, detail] = DeviceControls.setTorch(command.intent === 'flashlightOn', ko);
        return { success: done, detail };
      }
      case 'setBrightness': {
        const value = await DeviceControls.setBrightness(optNum(p.level), optNum(p.delta));
        return ok(`${Math.trunc(value * 100)}%`);
      }
      case 'setVolume': {
        const value = await DeviceControls.setVolume(optNum(p.level), optNum(p.delta));
        return ok(`${Math.trunc(value * 100)}%`);
      }
      case 'batteryStatus': { const d = DeviceControls.batteryDescription(language); return ok(d, { spokenOverride: d }); }
      case 'timeQuery': { const d = DeviceControls.timeDescription(language); return ok(d, { spokenOverride: d }); }
      case 'dateQuery': { const d = DeviceControls.dateDescription(language); return ok(d, { spokenOverride: d }); }
      case 'setTimer': {
        const s = parseInt(p.seconds ?? '', 10);
        if (!(s > 0)) return fail(ko ? '몇 분으로 맞출지 말씀해 주십시오.' : 'How long should the timer run, sir?');
        const scheduled = await DeviceControls.scheduleTimer(s, language);
        return { success: scheduled, detail: scheduled ? '' : (ko ? '알림 권한이 필요합니다.' : 'Notification permission is required.') };
      }
      case 'setAlarm': {
        const h = parseInt(p.hour ?? '', 10);
        const m = parseInt(p.minute ?? '0', 10);
        if (!Number.isFinite(h) || !Number.isFinite(m)) return fail(ko ? '몇 시로 맞출지 말씀해 주십시오.' : 'For what time, sir?');
        const scheduled = await DeviceControls.scheduleAlarm(h, m, language);
        return { success: scheduled, detail: scheduled ? '' : (ko ? '알림 권한이 필요합니다.' : 'Notification permission is required.') };
      }
      case 'runShortcut': {
        const ran = await ShortcutsBridge.run(p.name ?? '');
        return { success: ran, detail: ran ? '' : (ko ? '단축어를 실행할 수 없습니다.' : 'The shortcut could not be run.') };
      }
      case 'systemSetting': {
        const set = await ShortcutsBridge.setSystemSetting(p.setting ?? '', p.value ?? 'toggle');
        if (set) return ok();
        // Windows Settings opened on the right page; otherwise a bridge script can add the setting.
        return fail(ShortcutsBridge.hasSettingsPage(p.setting ?? '')
          ? (ko ? '이 설정은 바로 바꾸지 못해 Windows 설정을 열었습니다.' : "I couldn't change that setting directly, so I've opened Windows Settings, sir.")
          : (ko ? "이 설정은 바꿀 수 없습니다. 문서 › Kyora › Bridge의 'Kyora Bridge' 스크립트로 추가할 수 있습니다." : "I can't change that setting, sir. A 'Kyora Bridge' script in Documents › Kyora › Bridge can add it."));
      }
      case 'call': {
        const [called, detail] = await c.personal.call(p.contact ?? '');
        if (!called) c.offerLink(URLOpener.lastRefused, ko ? '클릭하여 전화 걸기' : 'Click to call');
        return { success: called, detail: called ? '' : detail };
      }
      case 'message': {
        const [sent, detail] = await c.personal.message(p.contact ?? null, p.body ?? null);
        if (!sent) c.offerLink(URLOpener.lastRefused, ko ? '클릭하여 메시지 열기' : 'Click to open Messages');
        return { success: sent, detail: sent ? '' : detail };
      }
    }
    return fail('');
  }

  // Design (detailed 3D modelling) ------------------------------------------------------------------

  private async design(request: string, description: string | null, language: DetectedLanguage): Promise<CommandOutcome> {
    this.c.setSpaceOpen(true);
    const outcome = await this.c.scene.design(request, description, language);
    return ok(`${outcome.parts} parts`, { spokenOverride: outcome.report });
  }

  /** "make the wheels gold", "add a chimney", "remove the spoiler", "two more legs" → the same model, revised. */
  private async refine(request: string, language: DetectedLanguage): Promise<CommandOutcome> {
    if (!this.c.scene.hasDesignTarget()) return this.design(request, null, language);
    this.c.setSpaceOpen(true);
    const outcome = await this.c.scene.refine(request, language);
    return ok(`${outcome.parts} parts`, { spokenOverride: outcome.report });
  }
}

function noTarget(ko: boolean): string {
  return ko ? '대상 오브젝트를 찾지 못했습니다. 먼저 오브젝트를 만들거나 선택해 주십시오.' : "I couldn't find that object; please create or select one first.";
}
