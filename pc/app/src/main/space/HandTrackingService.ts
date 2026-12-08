// Camera hand tracking that drives the 3D space like a holographic workshop
// (Space3D/HandTrackingService.swift): pinch thumb and index to grab and drag, pinch with both hands
// and spread or close them to scale, twist to rotate. Switched off by button or voice
// ("hand tracking off" / "손 인식 꺼"). The landmarks come from the vision renderer's hand model on
// the shared front camera; the gestures are the original Core's (HandGestureInterpreter, run by the
// 3D space). Until the vision renderer is installed, hand tracking says so.
import type { HandLandmarks, Point2 } from '../core/CoreAPI';
import { privacyAccess } from '../platform/Privacy';
import type { CameraHub } from '../vision/types';

/** Core HandGestureEvent. */
export type HandGestureEvent =
  | { kind: 'pointer'; point: Point2 }
  | { kind: 'grabBegan'; point: Point2 }
  | { kind: 'grabMoved'; point: Point2 }
  | { kind: 'grabEnded'; point: Point2 }
  | { kind: 'twoHandBegan' }
  /** Ratio of the current to the initial distance between the two pinch points. */
  | { kind: 'twoHandScale'; ratio: number }
  /** Rotation (radians) relative to the initial two-hand angle. */
  | { kind: 'twoHandRotate'; radians: number }
  | { kind: 'twoHandEnded' }
  | { kind: 'handsLost' };

export class HandTrackingService {
  isRunning = false;
  status = '';
  /** Normalised (0…1, mirrored) fingertip points for the on-screen hand overlay. */
  overlayPoints: Point2[] = [];
  pinching = false;
  /** The shared camera, once the vision renderer runs. */
  hub: CameraHub | null = null;
  /** Turns landmarks into gestures (the Core's interpreter, mirrored); set with the 3D space. */
  interpret?: (hands: HandLandmarks[], time: number) => Promise<HandGestureEvent[]>;
  onEvents?: (events: HandGestureEvent[]) => void;
  onChange?: () => void;

  get installed(): boolean { return this.hub !== null && this.interpret !== undefined; }

  /** Uses the shared camera (front), so it can run together with live vision. */
  async start() {
    if (this.isRunning) return;
    const hub = this.hub;
    if (!hub || !this.interpret) {
      this.status = "Hand tracking isn't in this PC build yet — it arrives with the 3D space update";
      return;
    }
    hub.onHands = (hands, time) => { void this.handle(hands, time); };
    const ok = await hub.subscribe('hands', 'front');
    if (!ok) {
      const denied = (await privacyAccess('camera')) === 'denied';
      this.status = denied ? 'Camera permission denied' : 'No camera available';
      return;
    }
    this.isRunning = true;
    this.status = '';
    this.onChange?.();
  }

  stop() {
    if (!this.isRunning) return;
    this.hub?.unsubscribe('hands');
    this.isRunning = false;
    this.overlayPoints = [];
    this.onEvents?.([{ kind: 'handsLost' }]);
    this.onChange?.();
  }

  private async handle(hands: HandLandmarks[], time: number) {
    if (!this.isRunning || !this.interpret) return;
    const points: Point2[] = [];
    for (const h of hands) {
      for (const p of [h.thumb.tip, h.fingers[0]?.tip, h.wrist, h.fingers[1]?.mcp]) {
        if (p) points.push({ x: 1 - p.x, y: p.y });
      }
    }
    this.overlayPoints = points;
    const events = await this.interpret(hands, time);
    this.pinching = events.some((e) => ['grabBegan', 'grabMoved', 'twoHandBegan', 'twoHandScale', 'twoHandRotate'].includes(e.kind));
    if (events.length) this.onEvents?.(events);
    this.onChange?.();
  }
}
