// Commands of features this PC build does not have yet say so (support/Features.ts).
import { describe, expect, it } from 'vitest';
import { Features } from '../src/main/support/Features';

function controller(installed: Partial<Record<'scene' | 'hands' | 'vision' | 'studio' | 'video', boolean>>, screenAnalyzer = false): any {
  return {
    scene: { installed: !!installed.scene }, hands: { installed: !!installed.hands }, vision: { installed: !!installed.vision },
    studio: { installed: !!installed.studio }, video: { installed: !!installed.video }, screenShare: { analyzer: screenAnalyzer ? {} : null },
  };
}

describe('feature gate', () => {
  it('lets everything through once installed', () => {
    const all = controller({ scene: true, hands: true, vision: true, studio: true, video: true });
    for (const intent of ['open3D', 'createObject', 'handTrackingOn', 'cameraOn', 'describeScene', 'buildProgram', 'makeVideo'] as const) {
      expect(Features.missing(all, intent, false)).toBeNull();
    }
  });

  it('never blocks the core commands', () => {
    const none = controller({});
    for (const intent of ['wake', 'sleep', 'close3D', 'handTrackingOff', 'cameraOff', 'screenShareOn', 'screenShareOff', 'playMusic', 'openApp', 'setVolume', 'selfCheck'] as const) {
      expect(Features.missing(none, intent, true)).toBeNull();
    }
  });

  it('names the missing feature in the user\'s language', () => {
    const none = controller({});
    expect(Features.missing(none, 'createObject', true)).toBe('3D 공간은 아직 이 PC 버전에 들어 있지 않습니다. 다음 업데이트에서 제공됩니다.');
    expect(Features.missing(none, 'makeVideo', false)).toBe("The video studio isn't in this PC build yet, sir. It arrives with the next update.");
    expect(Features.missing(none, 'buildProgram', true)).toContain('스튜디오는');
  });

  it('needs the 3D space for hand tracking and only the screen analysis for "what is on my screen?"', () => {
    expect(Features.missing(controller({ hands: true }), 'handTrackingOn', false)).not.toBeNull();
    expect(Features.missing(controller({}, true), 'describeScene', false)).toBeNull();
    expect(Features.missing(controller({}, true), 'cameraOn', false)).not.toBeNull();
  });
});
