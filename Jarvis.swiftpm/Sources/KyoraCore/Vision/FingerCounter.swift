import Foundation

/// Counts extended fingers from hand-pose landmarks (normalised image points, any orientation).
/// A finger is up when its tip is clearly farther from the wrist than its middle joint; the
/// thumb is up when its tip is clearly away from the palm (index knuckle) compared with its
/// middle joint.
public enum FingerCounter {
    public struct Hand {
        public var wrist: Point2
        public var thumb: (tip: Point2, ip: Point2, mp: Point2)
        public var fingers: [(tip: Point2, pip: Point2, mcp: Point2)]   // index, middle, ring, little (any present)

        public init(wrist: Point2, thumb: (tip: Point2, ip: Point2, mp: Point2), fingers: [(tip: Point2, pip: Point2, mcp: Point2)]) {
            self.wrist = wrist
            self.thumb = thumb
            self.fingers = fingers
        }
    }

    public static func distance(_ a: Point2, _ b: Point2) -> Double {
        ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot()
    }

    public static func count(_ hand: Hand) -> Int {
        var up = 0
        for f in hand.fingers {
            let tip = distance(hand.wrist, f.tip)
            let pip = distance(hand.wrist, f.pip)
            if tip > pip * 1.12 { up += 1 }
        }
        // Thumb: compare against the index knuckle (the palm side), which works for either hand.
        if let indexMCP = hand.fingers.first?.mcp {
            let palmWidth = max(0.02, distance(indexMCP, hand.wrist) * 0.5)
            let tipAway = distance(hand.thumb.tip, indexMCP)
            let ipAway = distance(hand.thumb.ip, indexMCP)
            if tipAway > ipAway * 1.15 && tipAway > palmWidth { up += 1 }
        }
        return up
    }
}
