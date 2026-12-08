// Video production (Video/VideoStudio.swift): a request becomes a brief and a storyboard, the frames
// are rendered (2D styles by the original Core's renderers, the 3D styles on the RTX GPU), music,
// effects and narration are made on the PC, the result is checked and encoded with NVENC, and
// "make it longer" / "밤으로 바꿔줘" / "3D로" revise it. The video studio arrives with the video
// update; until then (`installed` false) its commands say so (support/Features.ts) and anything that
// still reaches it answers honestly.
import type { GrammarResult } from '../../shared/types';

/** A finished video (VideoResult). */
export interface VideoResult {
  file: string;
  title: string;
  seconds: number;
  style: string;
  thumbnail: string | null;
  renderSeconds: number;
}

export class VideoStudio {
  readonly installed: boolean = false;
  /** The language of the current video's conversation. */
  korean = false;
  isWorking = false;
  /** A video finished (or failed): the result and what to say. */
  onFinished?: (made: VideoResult | null, sentence: string) => void;

  /** Follow-up edits apply to the video just made (while its panel is open or shortly after). */
  acceptsEdits(_panelOpen: boolean): boolean { return false; }
  /** "Make it longer", "밤으로", "3D로" for the current video (Core VideoRouting.isVideoEdit). */
  async isVideoEdit(_text: string, _parsed: GrammarResult, _spaceOpen: boolean): Promise<boolean> { return false; }

  /** Start making a video; returns what Kyora says about it. */
  async make(_request: string, korean: boolean): Promise<string> {
    this.korean = korean;
    return VideoStudio.notInstalledText(korean);
  }

  /** Revise the current video (or make one when there is none). */
  async refine(request: string, korean: boolean): Promise<string> { return this.make(request, korean); }

  static notInstalledText(korean: boolean): string {
    return korean ? '영상 스튜디오는 아직 이 PC 버전에 들어 있지 않습니다. 다음 업데이트에서 제공됩니다.'
      : "The video studio isn't in this PC build yet, sir. It arrives with the next update.";
  }
}
