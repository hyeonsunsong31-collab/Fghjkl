// How the main process reaches the PC's eyes. On the iPad, CameraHub shared one AVCaptureSession
// between the camera window and hand tracking, and Apple Vision analysed frames off the main thread.
// On the PC, the vision renderer owns the webcam (getUserMedia) and analyses frames on the GPU
// (objects, people, faces, hands, text, codes, colours) into the same SceneSummary; the app hands
// these interfaces to the services once that renderer is running.
import type { SceneSummary } from '../core/CoreAPI';
import type { SeenHand } from '../../shared/vision';

export type CameraPosition = 'front' | 'back';
/** Who uses the camera: live vision, hand tracking, the "look at me" cue. */
export type CameraUser = 'vision' | 'hands' | 'attention';

/** The shared camera (CameraHub.swift): one webcam stream, used by the camera window ("vision")
 *  and hand tracking ("hands") at the same time. */
export interface CameraHub {
  /** Deliver frames to `name`, opening the camera if needed (on `position` when given); false when no camera opens. */
  subscribe(name: CameraUser, position?: CameraPosition): Promise<boolean>;
  unsubscribe(name: CameraUser): void;
  /** Switch the shared camera to the other side; false when this PC has no such camera. */
  use(position: CameraPosition): Promise<boolean>;
  /** The side the camera is on now ("back" = a world-facing or external camera). */
  readonly position: CameraPosition;
  /** The next analysis of the camera view (started at once when idle); null after `timeoutSeconds`. */
  next(timeoutSeconds: number): Promise<SceneSummary | null>;
  /** The newest camera frame as a JPEG. */
  jpegOfLatest(): Promise<Buffer | null>;
  /** Every analysis of the camera view (about every 1.5 s), with the frame as a JPEG data URL. */
  onScene?: (summary: SceneSummary, imageDataURL: string | null) => void;
  /** Where the nearest face looks, five times a second while "attention" is subscribed. */
  onAttention?: (face: { yaw: number; pitch: number; width: number } | null) => void;
  /** Hand landmarks of each frame while "hands" is subscribed (time in seconds). */
  onHands?: (hands: SeenHand[], time: number) => void;
  /** Why the last subscribe failed: the camera is refused, there is none, the hand model is missing. */
  readonly lastError?: 'denied' | 'no-camera' | 'no-model' | 'failed' | null;
  /** The open camera (a media device id), for the camera card's preview. */
  readonly deviceId?: string | null;
}

/** Analysis of one picture into what it shows (VisionEngine.analyze). */
export interface SceneAnalyzer {
  analyze(imageDataURL: string, source: SceneSummary['source']): Promise<SceneSummary>;
}
