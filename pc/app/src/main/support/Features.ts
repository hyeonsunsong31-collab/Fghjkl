// What this build of Kyora PC can do yet. The PC port arrives feature by feature (the 3D space with
// its hologram projection and hand tracking, camera vision, the studio, the video studio); until a
// feature's service is installed, its commands say so plainly instead of pretending to work. Once a
// service reports `installed`, its commands run exactly as on the iPad and this gate is transparent.
import type { JarvisController } from '../agent/JarvisController';
import type { CommandIntent } from '../../shared/types';

type Feature = 'space' | 'hands' | 'vision' | 'studio' | 'video';

const FEATURE: Partial<Record<CommandIntent, Feature>> = {
  open3D: 'space', createObject: 'space', generateModel: 'space', refineModel: 'space', setRenderStyle: 'space',
  cloneObject: 'space', deleteObject: 'space', selectObject: 'space', moveObject: 'space', scaleObject: 'space',
  rotateObject: 'space', colorObject: 'space', undo: 'space', redo: 'space', exportModel: 'space',
  saveWallpaper: 'space', clearScene: 'space', resetCamera: 'space',
  handTrackingOn: 'hands',
  cameraOn: 'vision', switchCamera: 'vision', describeScene: 'vision',
  openStudio: 'studio', buildProgram: 'studio',
  makeVideo: 'video', refineVideo: 'video', openVideoStudio: 'video',
};

const NAMES: Record<Feature, { ko: string; en: string }> = {
  space: { ko: '3D 공간은', en: 'The 3D space' },
  hands: { ko: '손 인식은', en: 'Hand tracking' },
  vision: { ko: '카메라 비전은', en: 'Camera vision' },
  studio: { ko: '스튜디오는', en: 'The studio' },
  video: { ko: '영상 스튜디오는', en: 'The video studio' },
};

export const Features = {
  /** Why `intent` cannot run in this build (in the user's language), or null when it can. */
  missing(c: JarvisController, intent: CommandIntent, korean: boolean): string | null {
    const feature = FEATURE[intent];
    if (!feature || this.installed(c, feature, intent)) return null;
    const name = NAMES[feature];
    return korean ? `${name.ko} 아직 이 PC 버전에 들어 있지 않습니다. 다음 업데이트에서 제공됩니다.`
      : `${name.en} isn't in this PC build yet, sir. It arrives with the next update.`;
  },

  installed(c: JarvisController, feature: Feature, intent: CommandIntent): boolean {
    switch (feature) {
      case 'space': return c.scene.installed;
      case 'hands': return c.scene.installed && c.hands.installed;
      // "What's on my screen?" needs only the screen's analysis.
      case 'vision': return c.vision.installed || (intent === 'describeScene' && c.screenShare.analyzer !== null);
      case 'studio': return c.studio.installed;
      case 'video': return c.video.installed;
    }
  },
};
