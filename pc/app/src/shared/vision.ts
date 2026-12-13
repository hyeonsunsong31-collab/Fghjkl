// What the camera sees of hands, as the main process, the camera's page and the 3D space share it.
// The landmarks are FingerCounter.Hand's (the Core), the gestures are the Core's HandGestureEvent.

export interface Point2 { x: number; y: number }

/** A hand's landmarks in the camera picture (0…1 from the top left, not mirrored): FingerCounter.Hand. */
export interface HandPoints {
  wrist: Point2;
  thumb: { tip: Point2; ip: Point2; mp: Point2 };
  /** Index, middle, ring, little. */
  fingers: { tip: Point2; pip: Point2; mcp: Point2 }[];
}

/** One hand the camera sees: its landmarks, how sure the hand model is (0…1), and which hand it is. */
export interface SeenHand extends HandPoints {
  confidence: number;
  chirality: 'left' | 'right' | null;
}

/** Core HandGestureEvent (HandGestureInterpreter): what the hands did in one camera frame. */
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

/** MediaPipe's 21 hand landmarks (wrist, then four per finger from the base) as FingerCounter.Hand. */
export function handPoints(landmarks: readonly { x: number; y: number }[]): HandPoints {
  const p = (i: number): Point2 => ({ x: landmarks[i].x, y: landmarks[i].y });
  return {
    wrist: p(0),
    thumb: { tip: p(4), ip: p(3), mp: p(2) },
    fingers: [
      { tip: p(8), pip: p(6), mcp: p(5) },
      { tip: p(12), pip: p(10), mcp: p(9) },
      { tip: p(16), pip: p(14), mcp: p(13) },
      { tip: p(20), pip: p(18), mcp: p(17) },
    ],
  };
}

/** What the camera page's models found in one picture (VisionEngine.run's requests, MediaPipe's): the
 *  objects (COCO), what the picture shows (ImageNet), faces, hands, codes, and 24 × 24 colour samples
 *  (r, g, b from 0 to 1). Text is read in the main process, the colours named by the Core. */
export interface FrameAnalysis {
  width: number;
  height: number;
  objects: { name: string; score: number }[];
  classes: { name: string; score: number }[];
  faces: number;
  hands: HandPoints[];
  barcodes: string[];
  rgb: number[];
}
