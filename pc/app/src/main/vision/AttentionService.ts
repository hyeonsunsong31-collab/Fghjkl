// The optional "look at me" cue for telling whether the user talks to Kyora (Vision/AttentionService
// .swift): while Kyora is awake and the option is on, the front camera checks about five times a second
// whether a face looks at the screen. Nothing is recorded or kept but "looking / looking away / nobody"
// for the last 15 seconds; the frames never leave the camera page.
import type { Attention } from '../voice/AddresseeService';
import { Log } from '../support/log';
import type { CameraHub } from './types';

export class AttentionService {
  running = false;
  private samples: { time: number; state: Attention }[] = [];

  constructor(private readonly hub: CameraHub) {}

  /** Start watching (the camera another feature already has on, else the front one); false when there
   *  is no camera, no permission, or the face model is not downloaded yet. */
  async start(): Promise<boolean> {
    if (this.running) return true;
    this.hub.onAttention = (face) => this.note(face);
    const ok = await this.hub.subscribe('attention', 'front');
    this.running = ok;
    Log.agent.info(`Attention: camera ${ok ? 'on' : 'unavailable'}`);
    return ok;
  }

  stop() {
    if (!this.running) return;
    this.running = false;
    this.hub.unsubscribe('attention');
    this.samples = [];
  }

  /** Where the user looked between `start` and `end` (ms since 1970): looking if at least 40 % of the
   *  samples say so, away if any looked away, else nobody; unknown without samples. */
  attention(start: number, end: number): Attention {
    const from = start - 500, to = end + 300;
    const window = this.samples.filter((s) => s.time >= from && s.time <= to);
    if (!window.length) return 'unknown';
    const looking = window.filter((s) => s.state === 'lookingAtScreen').length;
    if (looking >= window.length * 0.4) return 'lookingAtScreen';
    if (window.some((s) => s.state === 'lookingAway')) return 'lookingAway';
    return 'noFace';
  }

  /** One look: the largest face facing the screen (|yaw| ≤ 0.5, |pitch| ≤ 0.45) and near enough (at
   *  least a tenth of the picture wide). */
  private note(face: { yaw: number; pitch: number; width: number } | null) {
    let state: Attention = 'noFace';
    if (face) {
      const facing = Math.abs(face.yaw) <= 0.5 && Math.abs(face.pitch) <= 0.45;
      const near = face.width >= 0.1;
      state = facing && near ? 'lookingAtScreen' : 'lookingAway';
    }
    const now = Date.now();
    this.samples.push({ time: now, state });
    this.samples = this.samples.filter((s) => now - s.time <= 15_000);
  }
}
