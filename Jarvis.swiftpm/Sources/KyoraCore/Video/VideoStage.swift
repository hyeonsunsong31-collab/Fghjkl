import Foundation

/// An actor and its pose at one moment.
public struct PosedActor {
    public var track: ActorTrack
    public var pose: ActorPose

    public init(track: ActorTrack, pose: ActorPose) {
        self.track = track
        self.pose = pose
    }
}

/// An effect running at one moment (`progress` 0…1 over its duration).
public struct ActiveEffect {
    public var effect: ShotEffect
    public var age: Double
    public var progress: Double

    public init(effect: ShotEffect, age: Double, progress: Double) {
        self.effect = effect
        self.age = age
        self.progress = progress
    }
}

/// Everything a renderer needs for one frame: the shot, camera, light and weather,
/// posed actors, running effects, fades and text. Renderers draw only from this, so
/// every style tells the same story with the same timing.
public struct VideoFrame {
    public var time: Double
    public var shotIndex: Int
    public var shot: VideoShot
    public var local: Double
    public var camera: CameraState
    public var look: EnvironmentLook
    public var actors: [PosedActor]
    public var effects: [ActiveEffect]
    public var fade: Double
    public var fadeWhite: Bool
    public var overlays: [(overlay: TextOverlay, opacity: Double)]

    public static func make(_ plan: VideoPlan, at time: Double) -> VideoFrame {
        let t: Double = time.clamped(0, Swift.max(plan.duration - 1e-6, 0))
        let found = plan.shot(at: t)
        let shot: VideoShot = found.shot
        let local: Double = found.local
        let camera: CameraState = VideoMotion.camera(shot, at: local, seed: plan.seed &+ UInt64(found.index))
        let look: EnvironmentLook = VideoEnvironment.look(setting: shot.setting, timeOfDay: shot.timeOfDay, weather: shot.weather)
        var actors: [PosedActor] = []
        for track in shot.actors {
            let pose: ActorPose = VideoMotion.pose(track, at: local)
            if pose.visible { actors.append(PosedActor(track: track, pose: pose)) }
        }
        var effects: [ActiveEffect] = []
        for e in shot.effects where local >= e.start && local <= e.start + e.duration {
            let age: Double = local - e.start
            effects.append(ActiveEffect(effect: e, age: age, progress: e.duration > 0 ? age / e.duration : 1))
        }
        let fade = plan.fade(at: t)
        var overlays: [(overlay: TextOverlay, opacity: Double)] = []
        for o in plan.overlays {
            let a: Double = o.opacity(at: t)
            if a > 0.001 { overlays.append((o, a)) }
        }
        return VideoFrame(time: t, shotIndex: found.index, shot: shot, local: local, camera: camera, look: look,
                          actors: actors, effects: effects, fade: fade.amount, fadeWhite: fade.white, overlays: overlays)
    }

    /// Where the lead actor is (for effects attached to it).
    public var lead: PosedActor? {
        if let id = shot.camera.focus, let a = actors.first(where: { $0.track.id == id }) { return a }
        return actors.first { $0.track.id < 90 } ?? actors.first
    }

    /// The camera for the flat styles. A wide 3D shot would leave the lead a speck in 2D,
    /// so the distance is capped until the lead fills `minLead` of the frame height, and
    /// the picture is shifted so the lead stands in the lower part of the frame (more
    /// scenery above, less empty ground below), as in hand-drawn layouts.
    public func flatCamera(width: Double, height: Double, maxPitch: Double, minLead: Double = 0.11) -> StageCamera {
        var c: CameraState = camera
        guard let lead = lead else { return StageCamera(c, width: width, height: height, maxPitch: maxPitch) }
        let info: VideoKinds.Info = VideoKinds.info(lead.track.kind)
        let size: Double = Swift.max(Swift.max(info.height, info.length * 0.5) * lead.track.scale, 0.05)
        let half: Double = tan(Swift.max(c.fov, 10) * Double.pi / 360)
        let far: Double = size / (minLead * 2 * half)
        if c.distance > far {
            // Coming closer, slide the target towards the lead along the ground (not up and
            // down, so hops and bobs still read as motion).
            let pull: Double = (1 - far / c.distance).clamped(0, 1)
            c.target = P3(c.target.x + (lead.pose.position.x - c.target.x) * pull, c.target.y,
                          c.target.z + (lead.pose.position.z - c.target.z) * pull)
            c.distance = far
        }
        let fraction: Double = size / (2 * c.distance * half)
        let plain = StageCamera(c, width: width, height: height, maxPitch: maxPitch)
        guard fraction < 0.7 else { return plain }
        let anchor = P3(c.target.x, Swift.max(0, c.target.y - size * 0.45), c.target.z)
        guard let p = plain.project(anchor) else { return plain }
        let feet: Double = Swift.min(0.74, Swift.max(0.6 + fraction * 0.5, fraction + 0.08))
        let shift: Double = ((feet * height - p.y) / height).clamped(-0.2, 0.28)
        return StageCamera(c, width: width, height: height, maxPitch: maxPitch, shift: shift)
    }

    /// Strength of a lightning flash right now (0…1).
    public var lightningFlash: Double {
        var f: Double = 0
        for e in effects where e.effect.kind == "lightning" {
            let p: Double = e.progress
            let v: Double = p < 0.15 ? 1 : (p < 0.3 ? 0.3 : (p < 0.45 ? 0.8 : Swift.max(0, 1 - (p - 0.45) * 2)))
            f = Swift.max(f, v)
        }
        return f
    }

    /// Strength of a "flash" effect (a hit) right now.
    public var hitFlash: Double {
        var f: Double = 0
        for e in effects where e.effect.kind == "flash" { f = Swift.max(f, 1 - e.progress) }
        return f
    }

    public init(time: Double, shotIndex: Int, shot: VideoShot, local: Double, camera: CameraState, look: EnvironmentLook, actors: [PosedActor], effects: [ActiveEffect], fade: Double, fadeWhite: Bool, overlays: [(overlay: TextOverlay, opacity: Double)]) {
        self.time = time
        self.shotIndex = shotIndex
        self.shot = shot
        self.local = local
        self.camera = camera
        self.look = look
        self.actors = actors
        self.effects = effects
        self.fade = fade
        self.fadeWhite = fadeWhite
        self.overlays = overlays
    }
}

/// A projected point: screen position and pixels per metre at that depth.
public struct StagePoint {
    public var x: Double
    public var y: Double
    public var scale: Double
    public var depth: Double

    public init(x: Double, y: Double, scale: Double, depth: Double) {
        self.x = x
        self.y = y
        self.scale = scale
        self.depth = depth
    }
}

/// A side-on camera for the 2D styles: a pinhole looking along -z with a shifted lens
/// for pitch, so vertical lines stay vertical (the flat, staged look of 2D animation).
public struct StageCamera {
    public let width: Double
    public let height: Double
    public let eye: P3
    public let focal: Double
    public let tilt: Double
    /// Screen row of the optical centre (the picture shifted down by a fraction of its height).
    public let centerY: Double

    public init(_ c: CameraState, width: Double, height: Double, maxPitch: Double = 28, shift: Double = 0) {
        self.width = width
        self.height = height
        centerY = height / 2 + shift * height
        let limit: Double = maxPitch * Double.pi / 180
        let pitch: Double = c.pitch.clamped(-0.17, limit)
        eye = P3(c.target.x + c.offset.x, c.target.y + c.offset.y + c.distance * sin(pitch), c.target.z + c.distance * cos(pitch))
        focal = (height / 2) / tan(Swift.max(c.fov, 10) * Double.pi / 360)
        tilt = tan(pitch)
    }

    public func project(_ p: P3) -> StagePoint? {
        let depth: Double = eye.z - p.z
        guard depth > 0.05 else { return nil }
        let k: Double = focal / depth
        let x: Double = width / 2 + (p.x - eye.x) * k
        let y: Double = centerY - ((p.y - eye.y) / depth + tilt) * focal
        return StagePoint(x: x, y: y, scale: k, depth: depth)
    }

    /// Screen row of the horizon.
    public var horizonY: Double { centerY - tilt * focal }

    /// Depth of the ground plane seen at a screen row (nil at or above the horizon).
    public func groundDepth(row y: Double, groundY: Double = 0) -> Double? {
        let v: Double = (y - centerY) / focal + tilt
        let h: Double = eye.y - groundY
        guard v > 1e-5, h > 0 else { return nil }
        return h / v
    }

    /// World x seen at a screen column at the given depth.
    public func worldX(screenX: Double, depth: Double) -> Double { eye.x + (screenX - width / 2) * depth / focal }

    /// Horizontal scroll of a backdrop layer at a depth, in pixels (parallax).
    public func scroll(depth: Double) -> Double { eye.x * focal / Swift.max(depth, 0.1) }
}

/// One particle of an effect, in world space or (for weather) screen space.
public struct VideoParticle {
    public enum Shape: String { case dot, star, heart, rect, streak, puff, flame, spark, flake, bubble, leaf, petal, glyph, bolt, glow, note }
    public var shape: Shape
    /// World position, or for `screen` particles x/y as fractions of the frame (0…1, y down).
    public var position: P3
    public var screen: Bool = false
    /// Size in metres (world) or as a fraction of the frame height (screen).
    public var size: Double
    public var color: VColor
    public var alpha: Double
    public var rotation: Double = 0
    /// Streaks: the tail offset (same units as position).
    public var tail: P3 = P3.zero
    public var glyph: String = ""
    /// Bolts: the zig-zag path.
    public var points: [P3] = []

    public init(shape: Shape, position: P3, screen: Bool = false, size: Double, color: VColor, alpha: Double, rotation: Double = 0, tail: P3 = P3.zero, glyph: String = "", points: [P3] = []) {
        self.shape = shape
        self.position = position
        self.screen = screen
        self.size = size
        self.color = color
        self.alpha = alpha
        self.rotation = rotation
        self.tail = tail
        self.glyph = glyph
        self.points = points
    }
}

/// Deterministic particles for every effect, shared by the 2D renderers (and as billboards in 3D).
public enum VideoParticles {
    public static let confettiColors: [String] = ["#FF5470", "#FFD166", "#06D6A0", "#4CC9F0", "#F72585", "#FFFFFF", "#9B5DE5"]

    public static func particles(_ frame: VideoFrame, seed: UInt64) -> [VideoParticle] {
        var out: [VideoParticle] = []
        for (i, active) in frame.effects.enumerated() {
            let s: UInt64 = seed &+ UInt64(i) &* 7919 &+ VideoRandom.seed(active.effect.kind)
            out.append(contentsOf: particles(active, frame: frame, seed: s))
        }
        return out
    }

    public static func particles(_ active: ActiveEffect, frame: VideoFrame, seed: UInt64) -> [VideoParticle] {
        let e: ShotEffect = active.effect
        let age: Double = active.age
        let p: Double = active.progress
        let base: VColor = e.color.map { VColor(hex: $0) } ?? VColor.white
        var rng = VideoRandom(seed)
        var out: [VideoParticle] = []
        let fadeOut: Double = p > 0.75 ? Swift.max(0, 1 - (p - 0.75) * 4) : 1
        switch e.kind {
        case "exclaim", "question":
            let pop: Double = Ease.backOut.apply((age / 0.25).clamped(0, 1))
            let bob: Double = sin(age * 6) * 0.03
            out.append(VideoParticle(shape: .glyph, position: e.position.plus(P3(0, bob + 0.1, 0)), size: 0.32 * pop * sizeHint(frame),
                                     color: e.kind == "exclaim" ? VColor(hex: "#FF4D4D") : VColor(hex: "#4DA6FF"), alpha: fadeOut,
                                     glyph: e.kind == "exclaim" ? "!" : "?"))
        case "zzz":
            let anchor: P3 = frame.lead.map { headTop($0) } ?? e.position
            for k in 0..<3 {
                let cycle: Double = VideoMotion.fract(age * 0.45 + Double(k) / 3)
                let rise: Double = cycle * 0.6 * sizeHint(frame)
                let sway: Double = sin(cycle * 6 + Double(k)) * 0.08 * sizeHint(frame)
                let a: Double = cycle < 0.15 ? cycle / 0.15 : (1 - cycle)
                out.append(VideoParticle(shape: .glyph, position: anchor.plus(P3(0.15 * sizeHint(frame) + sway, rise, 0)),
                                         size: (0.12 + cycle * 0.12) * sizeHint(frame), color: VColor(hex: "#BFD7FF"), alpha: a, glyph: "Z"))
            }
        case "sparkle":
            let n: Int = Int(10 * e.intensity) + 4
            for _ in 0..<n {
                let off = P3(rng.range(-0.6, 0.6), rng.range(-0.4, 0.6), rng.range(-0.2, 0.2)).times(sizeHint(frame))
                let delay: Double = rng.range(0, 0.5)
                let life: Double = rng.range(0.35, 0.7)
                let local: Double = (age - delay) / life
                if local < 0 || local > 1 { continue }
                let twinkle: Double = sin(local * Double.pi)
                out.append(VideoParticle(shape: .star, position: e.position.plus(off), size: 0.12 * twinkle * sizeHint(frame),
                                         color: base, alpha: twinkle, rotation: local * 1.5))
            }
        case "hearts":
            for k in 0..<6 {
                let delay: Double = Double(k) * 0.16
                let local: Double = (age - delay) / 1.0
                if local < 0 || local > 1 { continue }
                let x: Double = rng.range(-0.3, 0.3) + sin(local * 7 + Double(k)) * 0.06
                let rise: Double = local * 0.7
                out.append(VideoParticle(shape: .heart, position: e.position.plus(P3(x, rise, 0.05).times(sizeHint(frame))),
                                         size: (0.1 + 0.06 * sin(local * Double.pi)) * sizeHint(frame), color: base,
                                         alpha: local > 0.7 ? (1 - local) / 0.3 : 1))
            }
        case "confetti":
            let n: Int = 70
            for _ in 0..<n {
                let x0: Double = rng.range(-3, 3)
                let z0: Double = rng.range(-1.5, 1.5)
                let delay: Double = rng.range(0, 0.6)
                let fall: Double = rng.range(0.8, 1.4)
                let local: Double = age - delay
                if local < 0 { continue }
                let y: Double = e.position.y + 0.8 - local * fall
                if y < -0.2 { continue }
                let sway: Double = sin(local * rng.range(2, 5) + x0) * 0.25
                let c: VColor = VColor(hex: rng.pick(confettiColors))
                out.append(VideoParticle(shape: .rect, position: P3(e.position.x + x0 + sway, y, e.position.z + z0),
                                         size: 0.07 * sizeHint(frame), color: c, alpha: fadeOut, rotation: local * rng.range(3, 9)))
            }
        case "spark":
            let n: Int = Int(12 * e.intensity)
            for _ in 0..<n {
                let angle: Double = rng.range(0, 2 * Double.pi)
                let speed: Double = rng.range(1.2, 2.6) * sizeHint(frame)
                let r: Double = speed * p * 0.5
                let dir = P3(cos(angle), sin(angle), 0)
                out.append(VideoParticle(shape: .streak, position: e.position.plus(dir.times(r)), size: 0.03 * sizeHint(frame),
                                         color: base, alpha: 1 - p, tail: dir.times(-0.18 * sizeHint(frame) * (1 - p))))
            }
        case "flash":
            out.append(VideoParticle(shape: .glow, position: e.position, size: (0.6 + p * 0.8) * sizeHint(frame),
                                     color: VColor(hex: "#FFF6D0"), alpha: 1 - p))
        case "smoke":
            // Puffs billow out from the base and rise.
            let rate: Double = 14 * e.intensity
            let count: Int = Int(age * rate)
            let first: Int = Swift.max(0, count - 40)
            for k in first..<count {
                var r = VideoRandom(seed &+ UInt64(k) &* 31)
                let born: Double = Double(k) / rate
                let life: Double = 2.4
                let a: Double = (age - born) / life
                if a < 0 || a > 1 { continue }
                let side: Double = r.range(-1, 1)
                let spread: Double = 1.5 * a + 0.3
                let pos = P3(e.position.x + side * spread * 2.2, e.position.y + a * 1.6 + r.range(0, 0.4), e.position.z + r.range(-0.5, 0.5))
                out.append(VideoParticle(shape: .puff, position: pos, size: 0.5 + a * 1.6, color: base, alpha: (1 - a) * 0.8))
            }
        case "fire":
            // Exhaust under the lead (a rocket) or flames at the effect's position.
            guard let anchor = frame.lead else { break }
            let bottom: P3 = anchor.pose.position
            let h: Double = VideoKinds.height(anchor.track)
            let width: Double = Swift.max(0.25, VideoKinds.info(anchor.track.kind).length * anchor.track.scale * 0.35)
            let n: Int = Int(26 * e.intensity)
            for k in 0..<n {
                var r = VideoRandom(seed &+ UInt64(k) &* 131)
                let life: Double = r.range(0.25, 0.5)
                let phase: Double = VideoMotion.fract(age / life + r.unit())
                let down: Double = phase * h * 0.35 * e.intensity
                let pos = P3(bottom.x + r.range(-1, 1) * width * (0.4 + phase), bottom.y - down, bottom.z + r.range(-0.2, 0.2))
                let c: VColor = base.mixed(VColor(hex: "#FFF4C0"), 1 - phase).mixed(VColor(hex: "#FF4A1C"), phase * 0.6)
                out.append(VideoParticle(shape: .flame, position: pos, size: width * (1.1 - phase * 0.7), color: c, alpha: 1 - phase * 0.8))
            }
        case "trail":
            guard let anchor = frame.lead else { break }
            let track: ActorTrack = anchor.track
            let rate: Double = 10
            let count: Int = Int(age * rate)
            let first: Int = Swift.max(0, count - 50)
            for k in first..<count {
                var r = VideoRandom(seed &+ UInt64(k) &* 17)
                let born: Double = e.start + Double(k) / rate
                let a: Double = (age - Double(k) / rate) / 4.0
                if a < 0 || a > 1 { continue }
                let at: P3 = VideoMotion.position(track, at: born)
                let pos = P3(at.x + r.range(-0.3, 0.3) + a * 1.5 * r.range(-1, 1), at.y - 0.3, at.z + r.range(-0.3, 0.3))
                out.append(VideoParticle(shape: .puff, position: pos, size: 0.8 + a * 3, color: base, alpha: (1 - a) * 0.75))
            }
        case "firework":
            let riseTime: Double = 0.45
            let c: VColor = base
            if age < riseTime {
                let u: Double = age / riseTime
                let pos = P3(e.position.x, e.position.y - (1 - u) * 6, e.position.z)
                out.append(VideoParticle(shape: .streak, position: pos, size: 0.06, color: VColor(hex: "#FFE9B0"), alpha: 1, tail: P3(0, -0.8, 0)))
            } else {
                let b: Double = (age - riseTime) / Swift.max(e.duration - riseTime, 0.1)
                let n: Int = Int(46 * e.intensity)
                let radius: Double = 3.2 * e.intensity
                for _ in 0..<n {
                    let angle: Double = rng.range(0, 2 * Double.pi)
                    let tiltZ: Double = rng.range(-1, 1)
                    let r: Double = radius * (1 - pow(1 - b, 3)) * rng.range(0.75, 1)
                    let dir = P3(cos(angle) * (1 - tiltZ * tiltZ).squareRoot(), sin(angle) * (1 - tiltZ * tiltZ).squareRoot(), tiltZ)
                    let sag: Double = b * b * 1.6
                    let pos = P3(e.position.x + dir.x * r, e.position.y + dir.y * r - sag, e.position.z + dir.z * r)
                    let twinkle: Double = b > 0.6 ? (sin(b * 60 + angle * 9) > 0 ? 1 : 0.35) : 1
                    out.append(VideoParticle(shape: .spark, position: pos, size: 0.09, color: c.mixed(.white, Swift.max(0, 0.6 - b)),
                                             alpha: (1 - b) * twinkle, tail: dir.times(-0.35 * (1 - b))))
                }
                if b < 0.25 { out.append(VideoParticle(shape: .glow, position: e.position, size: radius * 0.9, color: c, alpha: (0.25 - b) * 2)) }
            }
        case "lightning":
            if p < 0.6 {
                var pts: [P3] = []
                var x: Double = e.position.x
                var y: Double = e.position.y
                pts.append(P3(x, y, e.position.z))
                while y > 0 {
                    x += rng.range(-1.4, 1.4)
                    y -= rng.range(1.2, 2.4)
                    pts.append(P3(x, Swift.max(y, 0), e.position.z))
                }
                out.append(VideoParticle(shape: .bolt, position: e.position, size: 0.25, color: VColor(hex: "#F4F7FF"), alpha: 1 - p / 0.6, points: pts))
            }
        case "shootingStar":
            let pos = e.position.plus(P3(p * 9, -p * 3.5, 0))
            out.append(VideoParticle(shape: .streak, position: pos, size: 0.12, color: VColor(hex: "#FFFDE8"),
                                     alpha: sin(p * Double.pi), tail: P3(-2.6, 1, 0)))
        default:
            out.append(contentsOf: ambient(e.kind, intensity: e.intensity, time: frame.local, frame: frame, seed: seed))
        }
        return out
    }

    /// Weather and atmosphere drawn over the whole frame (screen space; drift with the camera).
    public static func ambient(_ kind: String, intensity: Double, time t: Double, frame: VideoFrame, seed: UInt64) -> [VideoParticle] {
        var out: [VideoParticle] = []
        var rng = VideoRandom(seed)
        let drift: Double = frame.camera.target.x * 0.04
        func wrap(_ v: Double) -> Double { v - v.rounded(.down) }
        switch kind {
        case "rain":
            let n: Int = Int(110 * intensity)
            for _ in 0..<n {
                let x0: Double = rng.unit()
                let speed: Double = rng.range(1.6, 2.4)
                let y: Double = wrap(rng.unit() + t * speed)
                let x: Double = wrap(x0 - drift - y * 0.12)
                out.append(VideoParticle(shape: .streak, position: P3(x, y, 0), screen: true, size: 0.002,
                                         color: VColor(hex: "#C9DBF2"), alpha: rng.range(0.35, 0.7), tail: P3(0.012, -0.05, 0)))
            }
        case "snow":
            let n: Int = Int(90 * intensity)
            for _ in 0..<n {
                let x0: Double = rng.unit()
                let speed: Double = rng.range(0.08, 0.16)
                let y: Double = wrap(rng.unit() + t * speed)
                let x: Double = wrap(x0 - drift + sin(t * rng.range(0.8, 1.6) + x0 * 20) * 0.015)
                out.append(VideoParticle(shape: .flake, position: P3(x, y, 0), screen: true, size: rng.range(0.004, 0.01),
                                         color: .white, alpha: rng.range(0.6, 1)))
            }
        case "bubbles":
            for _ in 0..<26 {
                let x0: Double = rng.unit()
                let speed: Double = rng.range(0.06, 0.14)
                let y: Double = 1 - wrap(rng.unit() + t * speed)
                let x: Double = wrap(x0 - drift * 0.5 + sin(t * 2 + x0 * 30) * 0.01)
                out.append(VideoParticle(shape: .bubble, position: P3(x, y, 0), screen: true, size: rng.range(0.006, 0.018),
                                         color: VColor(hex: "#DDF6FF"), alpha: 0.7))
            }
        case "fireflies":
            for k in 0..<22 {
                let x: Double = wrap(VideoNoise.value(t * 0.15, Double(k) * 3.1, seed: seed) * 1.6 - drift)
                let y: Double = 0.35 + VideoNoise.value(Double(k) * 1.7, t * 0.12, seed: seed &+ 9) * 0.6
                let glow: Double = 0.5 + 0.5 * sin(t * rng.range(2, 4) + Double(k))
                out.append(VideoParticle(shape: .glow, position: P3(x, y, 0), screen: true, size: 0.008,
                                         color: VColor(hex: "#E8FF7A"), alpha: glow))
            }
        case "embers":
            for _ in 0..<40 {
                let x0: Double = rng.unit()
                let speed: Double = rng.range(0.05, 0.12)
                let y: Double = 1 - wrap(rng.unit() + t * speed)
                let x: Double = wrap(x0 - drift + sin(t * 1.5 + x0 * 12) * 0.02)
                out.append(VideoParticle(shape: .dot, position: P3(x, y, 0), screen: true, size: rng.range(0.002, 0.005),
                                         color: VColor(hex: "#FF8A3D"), alpha: 1 - y * 0.5))
            }
        case "dust":
            for _ in 0..<30 {
                let x: Double = wrap(rng.unit() + t * rng.range(-0.01, 0.01) - drift)
                let y: Double = wrap(rng.unit() + sin(t * 0.5 + rng.unit() * 6) * 0.02)
                out.append(VideoParticle(shape: .dot, position: P3(x, y, 0), screen: true, size: 0.002,
                                         color: VColor(hex: "#F0E2C0"), alpha: 0.35 * intensity))
            }
        case "petals", "leaves":
            let n: Int = Int(24 * intensity)
            let colors: [String] = kind == "petals" ? ["#FFC0D9", "#FFD6E7", "#FFFFFF"] : ["#E8A33D", "#D9622B", "#9FBF3B"]
            for _ in 0..<n {
                let x0: Double = rng.unit()
                let speed: Double = rng.range(0.05, 0.1)
                let y: Double = wrap(rng.unit() + t * speed)
                let x: Double = wrap(x0 - drift - y * 0.2 + sin(t * 1.3 + x0 * 9) * 0.03)
                out.append(VideoParticle(shape: kind == "petals" ? .petal : .leaf, position: P3(x, y, 0), screen: true,
                                         size: rng.range(0.008, 0.014), color: VColor(hex: rng.pick(colors)), alpha: 0.9,
                                         rotation: t * rng.range(1, 3) + x0 * 6))
            }
        default:
            break
        }
        return out
    }

    /// A rough size factor so symbols suit big and small leads alike.
    public static func sizeHint(_ frame: VideoFrame) -> Double {
        guard let lead = frame.lead else { return 1 }
        return (VideoKinds.height(lead.track) / 0.9).clamped(0.6, 4)
    }

    public static func headTop(_ actor: PosedActor) -> P3 {
        let h: Double = VideoKinds.height(actor.track)
        return actor.pose.position.plus(P3(0, h * 1.05 + actor.pose.bob, 0))
    }
}
