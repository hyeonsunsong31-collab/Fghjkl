import Foundation

/// Where a character is and how its body moves at one moment of a shot. Renderers turn
/// this into drawing (2D), sprite frames (pixel art, HD-2D) or joint angles (3D).
public struct ActorPose: Equatable {
    public var position: P3
    public var velocity: P3
    /// Facing direction about the vertical axis in radians: 0 faces the camera (+z), π/2 faces +x.
    public var heading: Double
    public var facingRight: Bool
    /// Gait cycle 0..<1 (steps, wing beats, tail strokes).
    public var phase: Double
    /// Distance travelled along the path (for rolling balls and wheels).
    public var travelled: Double
    /// Vertical bounce added to the position (metres).
    public var bob: Double
    /// 1 = normal; above 1 stretched up, below 1 squashed (landing, anticipation).
    public var squash: Double
    /// Forward lean in radians (running, accelerating).
    public var lean: Double
    /// Extra turn about the vertical axis in radians (dancing, spinning).
    public var spin: Double
    /// Wing, fin or arm swing (-1…1).
    public var flap: Double
    /// Grows from 0 to 1 when an actor appears or a plant grows.
    public var growth: Double
    public var visible: Bool
    public var speed: Double

    public init(position: P3, velocity: P3, heading: Double, facingRight: Bool, phase: Double, travelled: Double, bob: Double, squash: Double, lean: Double, spin: Double, flap: Double, growth: Double, visible: Bool, speed: Double) {
        self.position = position
        self.velocity = velocity
        self.heading = heading
        self.facingRight = facingRight
        self.phase = phase
        self.travelled = travelled
        self.bob = bob
        self.squash = squash
        self.lean = lean
        self.spin = spin
        self.flap = flap
        self.growth = growth
        self.visible = visible
        self.speed = speed
    }
}

/// What the camera sees at one moment.
public struct CameraState: Equatable {
    public var target: P3
    public var distance: Double
    public var yaw: Double
    public var pitch: Double
    /// Vertical field of view in degrees.
    public var fov: Double
    public var offset: P3

    /// Camera position.
    public var eye: P3 {
        let horizontal: Double = distance * cos(pitch)
        let p = P3(sin(yaw) * horizontal, sin(pitch) * distance, cos(yaw) * horizontal)
        return target.plus(p).plus(offset)
    }

    /// Height of the visible area at the target (world units), for flat renderers.
    public var viewHeight: Double { 2 * distance * tan(fov * Double.pi / 360) }

    public init(target: P3, distance: Double, yaw: Double, pitch: Double, fov: Double, offset: P3) {
        self.target = target
        self.distance = distance
        self.yaw = yaw
        self.pitch = pitch
        self.fov = fov
        self.offset = offset
    }
}

/// Nominal sizes and gaits of everything that can appear (metres).
public enum VideoKinds {
    public struct Info {
        /// Length along the direction of travel and height.
        public var length: Double
        public var height: Double
        /// Distance per gait cycle when walking (running uses 1.8×).
        public var stride: Double
        /// Natural speed when walking (m/s).
        public var walkSpeed: Double

        public init(length: Double, height: Double, stride: Double, walkSpeed: Double) {
            self.length = length
            self.height = height
            self.stride = stride
            self.walkSpeed = walkSpeed
        }
    }

    public static func info(_ kind: String) -> Info {
        switch kind {
        case "cat": return Info(length: 0.55, height: 0.35, stride: 0.32, walkSpeed: 0.7)
        case "dog": return Info(length: 0.7, height: 0.5, stride: 0.42, walkSpeed: 0.9)
        case "rabbit": return Info(length: 0.4, height: 0.35, stride: 0.5, walkSpeed: 0.9)
        case "fox": return Info(length: 0.7, height: 0.45, stride: 0.42, walkSpeed: 0.9)
        case "bear": return Info(length: 1.4, height: 1.0, stride: 0.7, walkSpeed: 0.8)
        case "penguin": return Info(length: 0.4, height: 0.7, stride: 0.14, walkSpeed: 0.35)
        case "frog": return Info(length: 0.2, height: 0.15, stride: 0.35, walkSpeed: 0.5)
        case "turtle": return Info(length: 0.5, height: 0.25, stride: 0.12, walkSpeed: 0.15)
        case "horse", "unicorn": return Info(length: 2.2, height: 1.7, stride: 1.4, walkSpeed: 1.6)
        case "dinosaur": return Info(length: 5.0, height: 3.0, stride: 1.8, walkSpeed: 1.6)
        case "dragon": return Info(length: 5.0, height: 2.6, stride: 1.6, walkSpeed: 1.5)
        case "bird": return Info(length: 0.3, height: 0.25, stride: 0.12, walkSpeed: 0.3)
        case "butterfly": return Info(length: 0.12, height: 0.1, stride: 0.1, walkSpeed: 0.3)
        case "fish": return Info(length: 0.4, height: 0.2, stride: 0.4, walkSpeed: 0.5)
        case "whale": return Info(length: 6.0, height: 2.0, stride: 3.0, walkSpeed: 1.6)
        case "dolphin": return Info(length: 2.2, height: 0.7, stride: 1.4, walkSpeed: 2.0)
        case "shark": return Info(length: 3.0, height: 1.0, stride: 1.6, walkSpeed: 1.4)
        case "slime": return Info(length: 0.5, height: 0.4, stride: 0.45, walkSpeed: 0.5)
        case "monster": return Info(length: 1.0, height: 1.5, stride: 0.6, walkSpeed: 0.8)
        case "ghost": return Info(length: 0.7, height: 1.2, stride: 0.6, walkSpeed: 0.5)
        case "robot": return Info(length: 0.7, height: 1.8, stride: 0.7, walkSpeed: 1.0)
        case "astronaut", "knight", "wizard", "princess", "ninja", "boy", "people": return Info(length: 0.5, height: 1.75, stride: 0.75, walkSpeed: 1.3)
        case "girl": return Info(length: 0.45, height: 1.65, stride: 0.7, walkSpeed: 1.25)
        case "car": return Info(length: 4.4, height: 1.4, stride: 2.0, walkSpeed: 12)
        case "truck": return Info(length: 7.0, height: 3.0, stride: 3.0, walkSpeed: 10)
        case "bus": return Info(length: 11.0, height: 3.2, stride: 3.0, walkSpeed: 9)
        case "train": return Info(length: 16.0, height: 4.0, stride: 3.0, walkSpeed: 14)
        case "bicycle": return Info(length: 1.8, height: 1.7, stride: 2.0, walkSpeed: 5)
        case "motorcycle": return Info(length: 2.1, height: 1.4, stride: 2.0, walkSpeed: 14)
        case "airplane": return Info(length: 12.0, height: 3.5, stride: 6.0, walkSpeed: 60)
        case "helicopter": return Info(length: 9.0, height: 3.0, stride: 4.0, walkSpeed: 25)
        case "rocket": return Info(length: 1.4, height: 9.0, stride: 4.0, walkSpeed: 8)
        case "spaceship": return Info(length: 8.0, height: 2.5, stride: 4.0, walkSpeed: 30)
        case "boat": return Info(length: 6.0, height: 4.0, stride: 3.0, walkSpeed: 4)
        case "submarine": return Info(length: 9.0, height: 2.5, stride: 3.0, walkSpeed: 3)
        case "balloon": return Info(length: 3.0, height: 4.0, stride: 2.0, walkSpeed: 1.2)
        case "ball": return Info(length: 0.3, height: 0.3, stride: 0.94, walkSpeed: 1.2)
        case "kite": return Info(length: 0.8, height: 0.9, stride: 1.0, walkSpeed: 1.0)
        case "star": return Info(length: 0.6, height: 0.6, stride: 2.0, walkSpeed: 8)
        case "planet": return Info(length: 6.0, height: 6.0, stride: 10, walkSpeed: 0)
        case "flower": return Info(length: 0.3, height: 0.5, stride: 1, walkSpeed: 0)
        case "tree": return Info(length: 2.5, height: 5.0, stride: 1, walkSpeed: 0)
        case "house": return Info(length: 6.0, height: 6.0, stride: 1, walkSpeed: 0)
        case "castle": return Info(length: 18.0, height: 16.0, stride: 1, walkSpeed: 0)
        default: return Info(length: 0.8, height: 0.8, stride: 0.5, walkSpeed: 0.8)
        }
    }

    /// Body height in metres, including the actor's own scale.
    public static func height(_ track: ActorTrack) -> Double { info(track.kind).height * track.scale }
}

public enum VideoMotion {
    /// Position on the path at shot time `t` (keys interpolated with each segment's easing).
    public static func position(_ track: ActorTrack, at t: Double) -> P3 {
        segment(track, at: t).position
    }

    private static func segment(_ track: ActorTrack, at t: Double) -> (position: P3, arc: Double) {
        let keys: [MotionKey] = track.keys
        guard let first = keys.first else { return (P3.zero, 0) }
        if t <= first.t || keys.count == 1 { return (first.position, 0) }
        for i in 1..<keys.count {
            let a: MotionKey = keys[i - 1]
            let b: MotionKey = keys[i]
            if t <= b.t {
                let span: Double = Swift.max(b.t - a.t, 1e-6)
                let u: Double = b.ease.apply((t - a.t) / span)
                let p: P3 = a.position.lerp(b.position, u)
                let arcA: Double = i - 1 < track.arc.count ? track.arc[i - 1] : 0
                let arcB: Double = i < track.arc.count ? track.arc[i] : arcA + a.position.distance(b.position)
                return (p, arcA + (arcB - arcA) * u)
            }
        }
        let last: MotionKey = keys[keys.count - 1]
        let arc: Double = track.arc.last ?? 0
        return (last.position, arc)
    }

    /// The full pose at shot time `t`.
    public static func pose(_ track: ActorTrack, at t: Double) -> ActorPose {
        let info: VideoKinds.Info = VideoKinds.info(track.kind)
        let here = segment(track, at: t)
        let dt: Double = 1.0 / 30
        let before: P3 = position(track, at: t - dt)
        let after: P3 = position(track, at: t + dt)
        let velocity: P3 = after.minus(before).times(1 / (2 * dt))
        let speed: Double = velocity.length
        let horizontalSpeed: Double = velocity.horizontalLength

        var pose = ActorPose(position: here.position, velocity: velocity, heading: 0, facingRight: true, phase: 0,
                             travelled: here.arc, bob: 0, squash: 1, lean: 0, spin: 0, flap: 0, growth: 1,
                             visible: t >= track.appear && t <= track.leave, speed: speed)
        // Facing: the direction of travel; standing still keeps the last direction of the path.
        let facing: P3 = horizontalSpeed > 0.05 ? velocity : overallDirection(track)
        pose.heading = atan2(facing.x, facing.z)
        pose.facingRight = facing.x >= 0 || (abs(facing.x) < 0.05 && track.id % 2 == 0)

        let scale: Double = track.scale
        let stride: Double = Swift.max(info.stride * scale, 0.05)
        let running: Bool = horizontalSpeed > info.walkSpeed * scale * 1.5
        let cyclePerMetre: Double = 1 / (stride * (running ? 1.8 : 1))
        let travelPhase: Double = here.arc * cyclePerMetre + track.phaseOffset
        let timePhase: Double = t * 1.6 + track.phaseOffset
        let moving: Bool = horizontalSpeed > 0.08

        let action: String = track.action(at: t)
        switch action {
        case "walk", "explore", "chase", "run", "race", "play", "wave":
            pose.phase = fract(moving ? travelPhase : timePhase * 0.25)
            if moving {
                let amplitude: Double = (running ? 0.1 : 0.045) * info.height * scale
                pose.bob = abs(sin(pose.phase * 2 * Double.pi)) * amplitude
                pose.lean = running ? 0.18 : 0.05
                pose.flap = sin(pose.phase * 2 * Double.pi)
            } else {
                // Breathing while standing.
                pose.squash = 1 + 0.02 * sin(t * 2.4 + track.phaseOffset)
                if action == "wave" { pose.flap = sin(t * 9) }
            }
        case "jump":
            // Hops: a parabola per hop with squash on landing and stretch in the air.
            let hopRate: Double = 1.4
            let hop: Double = fract(t * hopRate + track.phaseOffset)
            let height: Double = 0.55 * info.height * scale + 0.25 * scale
            pose.bob = 4 * height * hop * (1 - hop)
            pose.phase = hop
            if hop < 0.12 { pose.squash = 0.8 + hop * 1.6 } else if hop > 0.88 { pose.squash = 0.8 + (1 - hop) * 1.6 } else { pose.squash = 1.08 }
        case "fly", "launch", "land", "orbit", "float", "fall":
            pose.phase = fract(t * (info.length < 1 ? 3.5 : 1.2) + track.phaseOffset)
            pose.flap = sin(pose.phase * 2 * Double.pi)
            if action == "float" || action == "fly" { pose.bob = sin(t * 1.3 + track.phaseOffset) * 0.06 * Swift.max(info.height * scale, 0.3) }
            pose.lean = action == "launch" ? 0 : (velocity.y * -0.08).clamped(-0.35, 0.35)
        case "swim", "sail":
            pose.phase = fract(t * 1.4 + track.phaseOffset)
            pose.flap = sin(pose.phase * 2 * Double.pi)
            pose.bob = sin(t * 1.1 + track.phaseOffset) * 0.05 * info.height * scale
        case "dance":
            let beat: Double = t * 2.2 + track.phaseOffset
            pose.phase = fract(beat)
            pose.bob = abs(sin(beat * Double.pi)) * 0.12 * info.height * scale
            pose.spin = sin(beat * Double.pi * 0.5) * 0.9
            pose.flap = sin(beat * Double.pi * 2)
            pose.squash = 1 + 0.06 * sin(beat * Double.pi * 2)
        case "spin":
            pose.spin = t * 2 * Double.pi * 0.8
            pose.phase = fract(t)
        case "fight":
            pose.phase = fract(t * 1.8 + track.phaseOffset)
            pose.flap = sin(pose.phase * 2 * Double.pi)
            pose.lean = 0.15 + 0.15 * sin(t * 6 + track.phaseOffset)
            pose.bob = abs(sin(t * 3.6)) * 0.05 * info.height * scale
        case "sleep":
            pose.squash = 1 + 0.035 * sin(t * 1.6)
            pose.phase = fract(t * 0.25)
        case "eat":
            pose.phase = fract(t * 1.5)
            pose.flap = sin(pose.phase * 2 * Double.pi)
        case "grow":
            let span: Double = Swift.max(track.leave - track.appear, 0.1)
            pose.growth = Ease.backOut.apply((t - track.appear) / span).clamped(0.02, 1.15)
            pose.spin = sin(t * 1.5) * 0.05
        case "drive":
            pose.phase = fract(travelPhase)
            pose.bob = sin(t * 17 + track.phaseOffset) * 0.006 * info.height * scale
        default:
            pose.phase = fract(moving ? travelPhase : timePhase * 0.25)
            pose.squash = moving ? 1 : 1 + 0.02 * sin(t * 2.4 + track.phaseOffset)
            if moving { pose.bob = abs(sin(pose.phase * 2 * Double.pi)) * 0.04 * info.height * scale }
        }
        // Rolling things and wheels keep turning with the distance.
        if track.kind == "ball" && action != "jump" {
            pose.bob += abs(sin(here.arc * 2.2)) * 0.08 * scale
        }
        // Pop in when appearing.
        if pose.visible && action != "grow" {
            let age: Double = t - track.appear
            if track.appear > 0.01 && age < 0.35 { pose.growth = Ease.backOut.apply(age / 0.35) }
        }
        return pose
    }

    /// The general direction of a path (first to last key).
    public static func overallDirection(_ track: ActorTrack) -> P3 {
        guard let a = track.keys.first?.position, let b = track.keys.last?.position else { return P3(1, 0, 0) }
        let d: P3 = b.minus(a)
        return d.horizontalLength > 0.01 ? d : P3(track.id % 2 == 0 ? 1 : -1, 0, 0.2)
    }

    /// The camera at shot time `t`.
    public static func camera(_ shot: VideoShot, at t: Double, seed: UInt64) -> CameraState {
        let c: CameraPlan = shot.camera
        let u: Double = c.ease.apply(shot.duration > 0 ? t / shot.duration : 0)
        var target: P3 = c.targetFrom.lerp(c.targetTo, u)
        if let id = c.focus, let actor = shot.actors.first(where: { $0.id == id }) {
            // Follow smoothly: the average position over the last half second.
            var sum = P3.zero
            let samples = 6
            for k in 0..<samples {
                let back: Double = Double(k) * 0.1
                sum = sum.plus(position(actor, at: Swift.max(t - back, 0)))
            }
            let mean: P3 = sum.times(1 / Double(samples))
            let lift: Double = VideoKinds.height(actor) * 0.45
            target = P3(mean.x, mean.y + lift, mean.z).plus(target)
        }
        let distance: Double = c.distanceFrom + (c.distanceTo - c.distanceFrom) * u
        let yaw: Double = (c.yawFrom + (c.yawTo - c.yawFrom) * u) * Double.pi / 180
        let pitch: Double = (c.pitchFrom + (c.pitchTo - c.pitchFrom) * u) * Double.pi / 180
        var offset = P3.zero
        if c.shake > 0 {
            let s: Double = c.shake * 0.04 * distance
            let n1: Double = VideoNoise.fractal(t * 3.1, 0.5, octaves: 2, seed: seed) - 0.5
            let n2: Double = VideoNoise.fractal(t * 2.7, 7.5, octaves: 2, seed: seed) - 0.5
            offset = P3(n1 * s, n2 * s, 0)
        }
        return CameraState(target: target, distance: Swift.max(distance, 0.3), yaw: yaw, pitch: pitch, fov: c.fov, offset: offset)
    }

    public static func fract(_ x: Double) -> Double { x - x.rounded(.down) }
}
