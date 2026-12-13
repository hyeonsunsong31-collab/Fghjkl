// Screen sharing during a conversation (Vision/ScreenShareService.swift). On the iPad only Kyora's
// own screen could be watched live, and other apps reached Kyora as screenshots picked up from
// Photos. A PC can watch the whole screen — every app — live, so that is what sharing does here:
// the display the mouse is on, captured every 2 s. Each capture goes to the vision language model
// with the conversation and, once the vision renderer is installed (`analyzer`), is understood into
// the same SceneSummary as on the iPad. Screenshots saved while sharing (Win+PrtScn, the Snipping
// Tool) are picked up at once and described, as new screenshots were on the iPad.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import type { CoreAPI, SceneSummary } from '../core/CoreAPI';
import { SceneDescription } from './SceneDescription';
import type { SceneAnalyzer } from './types';
import { Log } from '../support/log';

/** Captures go to the vision model at this width (keeps a picture to about a thousand tokens). */
const CAPTURE_WIDTH = 1280;
/** …and are read at up to this width (small text stays readable, as VisionEngine.fitted's 2048). */
const READ_WIDTH = 2048;

export class ScreenShareService {
  isSharing = false;
  latest: SceneSummary | null = null;
  /** Where `latest` came from: "screen" (the live capture) or "screenshot". */
  latestOrigin = '';
  /** The latest capture as a JPEG data URL. */
  latestImage: string | null = null;
  /** When the latest capture arrived (ms since 1970; 0 = none yet). */
  latestAt = 0;
  /** The latest analysis as conversation context. */
  latestText = '';
  /** What the screen shows, in a sentence (the screen card). */
  caption = '';
  status = '';
  /** The caption follows the conversation's language. */
  korean: () => boolean = () => false;
  /** Understands a capture (the vision renderer), once installed. */
  analyzer: SceneAnalyzer | null = null;
  /** Whether the language model reads pictures (the vision projector is loaded). */
  modelCanSee: () => boolean = () => false;
  /** A new screenshot was understood: Kyora says what it sees (its sentence in either language). */
  onScreenshot?: (sentence: (korean: boolean) => string) => void;
  onChange?: () => void;

  private timer?: NodeJS.Timeout;
  private watcher?: fs.FSWatcher;
  private capturing = false;
  private latestScreenshotAt = 0;
  private seenScreenshots = new Set<string>();

  constructor(private readonly core: CoreAPI) {}

  /** Sharing can understand what is shown (an analyzer, or a language model that reads pictures). */
  get canSee(): boolean { return this.analyzer !== null || this.modelCanSee(); }

  /** Start sharing; returns what Kyora should say about it. */
  async start(korean: boolean): Promise<string> {
    if (!this.canSee) {
      this.status = 'Nothing installed yet understands the screen';
      return korean ? '화면을 이해하는 기능이 아직 이 PC 버전에 들어 있지 않아 화면 공유를 시작하지 않았습니다. 다음 업데이트에서 제공됩니다.'
        : "Nothing in this PC build can understand the screen yet, sir, so I haven't started sharing. It arrives with the next update.";
    }
    if (!this.isSharing) {
      this.isSharing = true;
      this.status = '';
      this.timer = setInterval(() => { void this.capture(); }, 2000);
      void this.capture();
      this.watchScreenshots();
      Log.agent.info(`Screen share: live capture every 2 s, analysis=${this.analyzer ? 'on' : 'language model only'}`);
      this.onChange?.();
    }
    return korean ? '화면 공유를 시작했습니다. 다른 앱까지 화면 전체를 실시간으로 봅니다. 스크린샷을 저장하시면 바로 보고 말씀드리겠습니다.'
      : "Screen sharing is on, sir. I can see your whole screen live, other apps included. Save a screenshot and I'll look at it straight away.";
  }

  stop() {
    if (!this.isSharing) return;
    if (this.timer) clearInterval(this.timer);
    this.timer = undefined;
    this.watcher?.close();
    this.watcher = undefined;
    this.isSharing = false;
    this.caption = '';
    Log.agent.info('Screen share: stopped');
    this.onChange?.();
  }

  /** A fresh, full look at what is shared: the newest screenshot if it is recent, else the screen now. */
  async describeNow(): Promise<SceneDescription | null> {
    if (this.latestOrigin === 'screenshot' && this.latest && Date.now() - this.latestScreenshotAt < 120_000) {
      return new SceneDescription(this.core, this.latest);
    }
    const grabbed = await this.grab();
    const image = grabbed?.model ?? null;
    if (image) { this.latestImage = image; this.latestAt = Date.now(); }
    if (!this.analyzer) return null;
    const source = grabbed?.read ?? this.latestImage;
    if (!source) return this.latest ? new SceneDescription(this.core, this.latest) : null;
    const summary = await this.analyzer.analyze(source, 'screen').catch(() => null);
    if (!summary) return this.latest ? new SceneDescription(this.core, this.latest) : null;
    await this.adopt(summary, 'screen');
    return new SceneDescription(this.core, summary);
  }

  // The live screen -------------------------------------------------------------------------------

  private async capture() {
    if (!this.isSharing || this.capturing) return;
    this.capturing = true;
    try {
      const grabbed = await this.grab();
      if (!grabbed || !this.isSharing) return;
      this.latestImage = grabbed.model;
      this.latestAt = Date.now();
      // A screenshot just shared stays the main subject for a while.
      const screenshotFresh = this.latestOrigin === 'screenshot' && Date.now() - this.latestScreenshotAt < 60_000;
      if (this.analyzer && !screenshotFresh) {
        const summary = await this.analyzer.analyze(grabbed.read, 'screen').catch(() => null);
        if (summary && this.isSharing) await this.adopt(summary, 'screen');
      }
      this.onChange?.();
    } finally {
      this.capturing = false;
    }
  }

  /** The display the mouse is on, as JPEG data URLs: for the vision model, and sharper for reading. */
  private async grab(): Promise<{ model: string; read: string } | null> {
    try {
      const { desktopCapturer, screen } = await import('electron');
      const display = screen.getDisplayNearestPoint(screen.getCursorScreenPoint());
      const w = display.size.width * display.scaleFactor;
      const h = display.size.height * display.scaleFactor;
      const scale = Math.min(1, READ_WIDTH / w);
      const sources = await desktopCapturer.getSources({ types: ['screen'], thumbnailSize: { width: Math.round(w * scale), height: Math.round(h * scale) } });
      const source = sources.find((s) => s.display_id === String(display.id)) ?? sources[0];
      if (!source || source.thumbnail.isEmpty()) return null;
      const full = source.thumbnail;
      const small = full.getSize().width > CAPTURE_WIDTH ? full.resize({ width: CAPTURE_WIDTH, quality: 'better' }) : full;
      return {
        model: 'data:image/jpeg;base64,' + small.toJPEG(80).toString('base64'),
        read: 'data:image/jpeg;base64,' + full.toJPEG(92).toString('base64'),
      };
    } catch (e: any) {
      this.status = `Screen capture failed: ${e?.message ?? e}`;
      Log.agent.error(`Screen share: ${this.status}`);
      return null;
    }
  }

  private async adopt(summary: SceneSummary, origin: 'screen' | 'screenshot') {
    this.latest = summary;
    this.latestOrigin = origin;
    try {
      const [context, caption] = await Promise.all([this.core.sceneContextText(summary), this.core.sceneSentence(summary, this.korean())]);
      this.latestText = context;
      this.caption = caption;
    } catch { /* next capture */ }
  }

  // Screenshots ------------------------------------------------------------------------------------

  /** Pictures › Screenshots, where Win+PrtScn and the Snipping Tool save. */
  private static screenshotsFolder(): string {
    return path.join(os.homedir(), 'Pictures', 'Screenshots');
  }

  private watchScreenshots() {
    const folder = ScreenShareService.screenshotsFolder();
    if (!fs.existsSync(folder)) return;
    const startedAt = Date.now();
    try {
      this.watcher = fs.watch(folder, (_event, name) => {
        if (!name || !/\.(png|jpe?g)$/i.test(String(name))) return;
        const file = path.join(folder, String(name));
        if (this.seenScreenshots.has(file)) return;
        // Let the writer finish the file, then read it once.
        setTimeout(() => {
          try { if (fs.statSync(file).mtimeMs < startedAt) return; } catch { return; }
          if (this.seenScreenshots.has(file)) return;
          this.seenScreenshots.add(file);
          void this.screenshot(file);
        }, 600);
      });
    } catch (e: any) {
      Log.agent.error(`Screen share: cannot watch screenshots (${e?.message ?? e})`);
    }
  }

  private async screenshot(file: string) {
    if (!this.isSharing) return;
    try {
      const { nativeImage } = await import('electron');
      let picture = nativeImage.createFromPath(file);
      if (picture.isEmpty()) return;
      const size = picture.getSize();
      if (size.width > 1800) picture = picture.resize({ width: 1800 });
      const image = 'data:image/jpeg;base64,' + picture.toJPEG(85).toString('base64');
      this.latestImage = image;
      this.latestAt = Date.now();
      this.latestScreenshotAt = Date.now();
      if (!this.analyzer) { this.latestOrigin = 'screenshot'; this.onChange?.(); return; }
      const summary = await this.analyzer.analyze(image, 'screen');
      await this.adopt(summary, 'screenshot');
      const [ko, en] = await Promise.all([this.core.sceneSentence(summary, true), this.core.sceneSentence(summary, false)]);
      Log.agent.info('Screen share: new screenshot understood');
      this.onScreenshot?.((korean) => (korean ? ko : en));
      this.onChange?.();
    } catch (e: any) {
      Log.agent.error(`Screen share: screenshot not read (${e?.message ?? e})`);
    }
  }
}
