// Camera hand tracking that drives the 3D space like a holographic workshop
// (Space3D/HandTrackingService.swift): pinch thumb and index to grab and drag, pinch with both hands
// and spread or close them to scale, twist to rotate. Switched off by button or voice
// ("hand tracking off" / "손 인식 꺼"). The landmarks come from the camera page's hand model (MediaPipe
// on the GPU, in place of Apple Vision) on the shared front camera; the gestures are the original
// Core's (HandGestureInterpreter, mirrored).
import type { HandGestureEvent, Point2, SeenHand } from '../../shared/vision';
import { privacyAccess } from '../platform/Privacy';
import type { CameraHub } from '../vision/types';

export type { HandGestureEvent } from '../../shared/vision';

export class HandTrackingService {
  isRunning = false;
  status = '';
  /** Normalised (0…1, mirrored) fingertip points for the on-screen hand overlay. */
  overlayPoints: Point2[] = [];
  pinching = false;
  /** The shared camera (the camera page). */
  hub: CameraHub | null = null;
  /** Turns landmarks into gestures (the Core's interpreter, mirrored). */
  interpret?: (hands: SeenHand[], time: number) => Promise<HandGestureEvent[]>;
  onEvents?: (events: HandGestureEvent[]) => void;
  /** Every camera frame (and when tracking stops): the fingertip dots to draw. */
  onOverlay?: (points: Point2[], running: boolean) => void;
  onChange?: () => void;
  /** Frames are interpreted one at a time and in order; one that arrives meanwhile replaces the waiting one. */
  private busy = false;
  private waiting: { hands: SeenHand[]; time: number } | null = null;

  get installed(): boolean { return this.hub !== null && this.interpret !== undefined; }

  /** Uses the shared camera (front), so it can run together with live vision. */
  async start() {
    if (this.isRunning) return;
    const hub = this.hub;
    if (!hub || !this.interpret) {
      this.status = 'Hand tracking is not available on this PC';
      return;
    }
    hub.onHands = (hands, time) => this.receive(hands, time);
    const ok = await hub.subscribe('hands', 'front');
    if (!ok) {
      if (hub.lastError === 'no-model') {
        this.status = 'The hand-tracking model has not been downloaded yet — it comes with the first-boot downloads';
      } else {
        const denied = hub.lastError === 'denied' || (await privacyAccess('camera')) === 'denied';
        this.status = denied ? 'Camera permission denied' : 'No camera available';
      }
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
    this.waiting = null;
    this.onOverlay?.([], false);
    this.onEvents?.([{ kind: 'handsLost' }]);
    this.onChange?.();
  }

  private receive(hands: SeenHand[], time: number) {
    if (!this.isRunning) return;
    if (this.busy) { this.waiting = { hands, time }; return; }
    void this.handle(hands, time);
  }

  private async handle(hands: SeenHand[], time: number) {
    if (!this.isRunning || !this.interpret) return;
    this.busy = true;
    try {
      const points: Point2[] = [];
      for (const h of hands) {
        for (const p of [h.thumb.tip, h.fingers[0]?.tip, h.wrist, h.fingers[1]?.mcp]) {
          if (p) points.push({ x: 1 - p.x, y: p.y });
        }
      }
      this.overlayPoints = points;
      const events = await this.interpret(hands, time);
      if (!this.isRunning) return;
      this.pinching = events.some((e) => ['grabBegan', 'grabMoved', 'twoHandBegan', 'twoHandScale', 'twoHandRotate'].includes(e.kind));
      this.onOverlay?.(points, true);
      if (events.length) this.onEvents?.(events);
    } catch {
      // The core restarted mid-frame: the next frame goes on.
    } finally {
      this.busy = false;
    }
    const next = this.waiting;
    this.waiting = null;
    if (next) void this.handle(next.hands, next.time);
  }
}
