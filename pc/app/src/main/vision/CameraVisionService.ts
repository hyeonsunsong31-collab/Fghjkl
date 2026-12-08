// Kyora's eyes during a conversation: the live camera, understood on the PC every moment
// (Vision/CameraVisionService.swift). The latest scene goes into every turn's context, so anything
// about what is in view can be asked ("what am I holding?", "read this", "how many fingers?",
// "what colour is my shirt?"). The camera itself and the analysis of its frames run in the vision
// renderer (`hub`); until that is installed, the camera says so instead of pretending to look.
import fs from 'node:fs';
import path from 'node:path';
import type { CoreAPI, SceneSummary } from '../core/CoreAPI';
import { newInboxFolder } from '../paths';
import { privacyAccess } from '../platform/Privacy';
import { SceneDescription } from './SceneDescription';
import type { CameraHub } from './types';
import { Log } from '../support/log';

/** The status when this build has no vision renderer yet. */
const NOT_INSTALLED = 'Camera vision is not installed in this build';

export class CameraVisionService {
  isOn = false;
  usingBackCamera = false;
  /** The latest understanding of the view (refreshed about every 1.5 s). */
  latest: SceneSummary | null = null;
  /** The latest frame as a JPEG data URL (for the vision language model and the camera window). */
  latestImage: string | null = null;
  /** When the latest analysis arrived (ms since 1970; 0 = none yet). */
  latestAt = 0;
  /** The latest analysis as conversation context. */
  latestText = '';
  /** One-line live caption for the camera window. */
  caption = '';
  status = '';
  cameraDenied = false;
  windowCollapsed = false;
  /** The shared camera, once the vision renderer runs. */
  hub: CameraHub | null = null;
  /** The caption follows the conversation's language. */
  korean: () => boolean = () => false;
  /** Something the camera window shows changed. */
  onChange?: () => void;

  constructor(private readonly core: CoreAPI) {}

  /** Camera vision exists in this build. */
  get installed(): boolean { return this.hub !== null; }

  async start(): Promise<boolean> {
    if (this.isOn) return true;
    const hub = this.hub;
    if (!hub) {
      this.cameraDenied = false;
      this.status = NOT_INSTALLED;
      Log.agent.error(`Vision: camera did not start (${this.status})`);
      return false;
    }
    hub.onScene = (summary, image) => { void this.receive(summary, image); };
    const ok = await hub.subscribe('vision');
    if (!ok) {
      const denied = (await privacyAccess('camera')) === 'denied';
      this.cameraDenied = denied;
      this.status = denied ? 'Camera permission is off (Settings › Privacy & security › Camera)' : 'No camera available';
      Log.agent.error(`Vision: camera did not start (${this.status})`);
      this.onChange?.();
      return false;
    }
    this.isOn = true;
    this.usingBackCamera = hub.position === 'back';
    this.status = '';
    Log.agent.info(`Vision: camera on (${this.usingBackCamera ? 'back' : 'front'})`);
    this.onChange?.();
    return true;
  }

  /** Why the camera is not on, in the user's language. */
  whyNotOn(korean: boolean): string {
    if (!this.status) return korean ? '카메라를 켤 수 없습니다.' : "I couldn't open the camera, sir.";
    if (this.status === NOT_INSTALLED) {
      return korean ? '카메라 비전은 아직 이 PC 버전에 들어 있지 않습니다. 다음 업데이트에서 제공됩니다.'
        : "Camera vision isn't in this PC build yet, sir. It arrives with the next update.";
    }
    if (this.cameraDenied) {
      return korean ? "카메라 권한이 꺼져 있습니다. 설정 › 개인 정보 및 보안 › 카메라에서 '카메라 액세스'와 '데스크톱 앱이 카메라에 액세스하도록 허용'을 켜 주십시오."
        : "Camera permission is off, sir. Please turn on 'Camera access' and 'Let desktop apps access your camera' in Settings › Privacy & security › Camera.";
    }
    return korean ? '이 PC에서 사용할 수 있는 카메라가 없습니다.' : "There's no camera available here, sir.";
  }

  stop() {
    if (!this.isOn) return;
    this.hub?.unsubscribe('vision');
    this.isOn = false;
    this.caption = '';
    Log.agent.info('Vision: camera off');
    this.onChange?.();
  }

  /** Switch cameras ("front", "back" or toggle). Hand tracking needs the front camera. */
  async switchCamera(request: string | null, handTracking: boolean, korean: boolean): Promise<[boolean, string]> {
    const hub = this.hub;
    if (!hub) {
      this.status = NOT_INSTALLED;
      return [false, this.whyNotOn(korean)];
    }
    const wantBack = request === 'back' ? true : request === 'front' ? false : hub.position !== 'back';
    if (wantBack && handTracking) {
      return [false, korean ? '손 인식은 전면 카메라가 필요합니다. 손 인식을 끄면 후면 카메라를 쓸 수 있습니다.'
        : 'Hand tracking needs the front camera, sir. Turn it off to use the back camera.'];
    }
    if (!this.isOn) await this.start();
    const ok = await hub.use(wantBack ? 'back' : 'front');
    this.usingBackCamera = hub.position === 'back';
    const name = this.usingBackCamera ? (korean ? '후면' : 'back') : (korean ? '전면' : 'front');
    this.onChange?.();
    return [ok, korean ? `${name} 카메라로 보고 있습니다.` : `Looking through the ${name} camera, sir.`];
  }

  /** A full look right now (turning the camera on if needed). */
  async describeNow(): Promise<SceneDescription | null> {
    if (!this.isOn && !(await this.start())) return null;
    const summary = await this.hub!.next(6);
    if (!summary) return null;
    await this.receive(summary, null);
    return new SceneDescription(this.core, summary);
  }

  /** The current frame as a JPEG file in Kyora's inbox (to attach to a message). */
  async capturePhoto(): Promise<string | null> {
    if (!this.isOn) {
      if (!(await this.start())) return null;
      await this.hub!.next(4);
    }
    const jpeg = await this.hub!.jpegOfLatest();
    if (!jpeg) return null;
    const file = path.join(newInboxFolder(), `camera-${Math.trunc(Date.now() / 1000)}.jpg`);
    try {
      await fs.promises.writeFile(file, jpeg);
      return file;
    } catch {
      return null;
    }
  }

  private async receive(summary: SceneSummary, image: string | null) {
    this.latest = summary;
    this.latestAt = Date.now();
    if (image) this.latestImage = image;
    try {
      const [caption, context] = await Promise.all([this.core.sceneSentence(summary, this.korean()), this.core.sceneContextText(summary)]);
      this.caption = caption;
      this.latestText = context;
    } catch { /* the Core restarts; the next frame brings a caption */ }
    this.onChange?.();
  }
}
