import Foundation

/// A jointed 3D model of a character, vehicle or thing for the 3D video styles.
/// Model space: the front faces +x (the way the actor travels), y is up, feet at y = 0,
/// sizes in metres at the actor's nominal height. Every part hangs from a joint, and
/// joints swing about an axis through their pivot (legs, arms, wings, tails, wheels...).
public struct VideoRig: Equatable {
    public enum Role: String, Codable, Equatable {
        case body, head, leg, arm, wing, tail, fin, wheel, rotor, propeller, jaw, ear, none
    }

    public struct Joint: Equatable {
        public var name: String
        public var role: Role
        /// Pivot in model space.
        public var pivot: SIMD3<Float>
        /// Unit axis of the main swing.
        public var axis: SIMD3<Float>
        /// Gait phase offset 0…1 (legs out of step, wings together).
        public var phase: Float
        /// Swing amplitude in degrees at full stride.
        public var amplitude: Float

        public init(name: String, role: Role, pivot: SIMD3<Float>, axis: SIMD3<Float>, phase: Float, amplitude: Float) {
            self.name = name
            self.role = role
            self.pivot = pivot
            self.axis = axis
            self.phase = phase
            self.amplitude = amplitude
        }
    }

    public var kind: String
    public var parts: [ModelSpec.Part]
    /// Joint name each part moves with (same count as `parts`; "body" is the root).
    public var partJoints: [String]
    public var joints: [Joint]
    /// Model height and length (metres).
    public var height: Float
    public var length: Float

    public func joint(_ name: String) -> Joint? { joints.first { $0.name == name } }

    /// Lowest and highest points of every part.
    public var bounds: (min: SIMD3<Float>, max: SIMD3<Float>) {
        var lo = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var hi = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        for p in parts {
            let b = p.bounds
            lo = SIMD3(Swift.min(lo.x, b.min.x), Swift.min(lo.y, b.min.y), Swift.min(lo.z, b.min.z))
            hi = SIMD3(Swift.max(hi.x, b.max.x), Swift.max(hi.y, b.max.y), Swift.max(hi.z, b.max.z))
        }
        return (lo, hi)
    }

    public init(kind: String, parts: [ModelSpec.Part], partJoints: [String], joints: [Joint], height: Float, length: Float) {
        self.kind = kind
        self.parts = parts
        self.partJoints = partJoints
        self.joints = joints
        self.height = height
        self.length = length
    }
}

/// Builds rigs part by part in units of the model's height.
public struct RigBuilder {
    public var parts: [ModelSpec.Part] = []
    public var partJoints: [String] = []
    public var joints: [VideoRig.Joint] = [VideoRig.Joint(name: "body", role: .body, pivot: .zero, axis: SIMD3(0, 0, 1), phase: 0, amplitude: 0)]
    public let main: String
    public let accent: String
    /// Metres per model unit.
    public let unit: Float

    public init(main: String, accent: String, unit: Float) {
        self.main = main
        self.accent = accent
        self.unit = unit
    }

    public mutating func joint(_ name: String, _ role: VideoRig.Role, at pivot: SIMD3<Float>, axis: SIMD3<Float> = SIMD3(0, 0, 1),
                        phase: Float = 0, amplitude: Float = 25) {
        joints.append(VideoRig.Joint(name: name, role: role, pivot: pivot * unit, axis: axis, phase: phase, amplitude: amplitude))
    }

    /// Adds a part; positions and sizes in model units, rotation in degrees.
    public mutating func add(_ name: String, _ shape: String, _ at: SIMD3<Float>, _ size: SIMD3<Float>, rot: SIMD3<Float> = .zero,
                      color: String, material: String = "plastic", param: Float = 0, joint: String = "body") {
        parts.append(ModelSpec.Part(name: name, shape: shape, position: at * unit, size: size * unit, rotation: rot, color: color,
                                    material: material, param: param))
        partJoints.append(joint)
    }

    /// A limb from `from` to `to` as a capsule of the given thickness.
    public mutating func limb(_ name: String, from a: SIMD3<Float>, to b: SIMD3<Float>, thickness: Float, color: String, joint: String) {
        let d: SIMD3<Float> = b - a
        let length: Float = (d.x * d.x + d.y * d.y + d.z * d.z).squareRoot()
        let mid: SIMD3<Float> = (a + b) * 0.5
        // Capsules stand along y. Rotations apply z, then x: z leans the axis to
        // (-sin z, cos z, 0), x then turns it to (-sin z, cos z cos x, cos z sin x).
        let yz: Float = (d.y * d.y + d.z * d.z).squareRoot()
        let tiltZ: Float = atan2f(-d.x, yz) * 180 / Float.pi
        let tiltX: Float = yz > 1e-6 ? atan2f(d.z, d.y) * 180 / Float.pi : 0
        add(name, "capsule", mid, SIMD3(thickness, length + thickness, thickness), rot: SIMD3(tiltX, 0, tiltZ), color: color, joint: joint)
    }

    /// A pair of eyes looking forward (+x) from a head at `center` with radius `r`.
    public mutating func eyes(head center: SIMD3<Float>, r: Float, spread: Float = 0.42, up: Float = 0.12, size: Float = 0.26, joint: String = "head") {
        for side in [Float(-1), 1] {
            let p = SIMD3<Float>(center.x + r * 0.82, center.y + r * up, center.z + side * r * spread)
            add("eye", "sphere", p, SIMD3(r * size, r * size * 1.15, r * size), color: "#1B1B24", material: "glass", joint: joint)
            add("eye shine", "sphere", p + SIMD3(r * size * 0.42, r * size * 0.25, 0), SIMD3(r * size * 0.32, r * size * 0.32, r * size * 0.32),
                color: "#FFFFFF", material: "emissive", joint: joint)
        }
    }

    /// The finished rig, its lowest point moved to y = 0 (feet, wheels, belly or keel).
    public func rig(kind: String) -> VideoRig {
        var lo = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var hi = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        for p in parts {
            let b = p.bounds
            lo = SIMD3(Swift.min(lo.x, b.min.x), Swift.min(lo.y, b.min.y), Swift.min(lo.z, b.min.z))
            hi = SIMD3(Swift.max(hi.x, b.max.x), Swift.max(hi.y, b.max.y), Swift.max(hi.z, b.max.z))
        }
        if !lo.y.isFinite { return VideoRig(kind: kind, parts: parts, partJoints: partJoints, joints: joints, height: 0, length: 0) }
        let lift = SIMD3<Float>(0, -lo.y, 0)
        let grounded: [ModelSpec.Part] = parts.map { p in
            var q = p
            q.position = p.position + lift
            return q
        }
        let groundedJoints: [VideoRig.Joint] = joints.map { j in
            var k = j
            k.pivot = j.pivot + lift
            return k
        }
        return VideoRig(kind: kind, parts: grounded, partJoints: partJoints, joints: groundedJoints, height: hi.y - lo.y, length: hi.x - lo.x)
    }
}

/// Every character and thing of the video vocabulary as a jointed model, plus the joint
/// angles for any moment of its motion.
public enum VideoRigs {
    public static func rig(for track: ActorTrack) -> VideoRig {
        rig(kind: track.kind, color: track.color, accent: track.accent, seed: UInt64(track.id) &* 7919)
    }

    public static func rig(kind: String, color: String, accent: String, seed: UInt64 = 0) -> VideoRig {
        let info: VideoKinds.Info = VideoKinds.info(kind)
        var raw: VideoRig
        switch kind {
        case "cat", "dog", "fox", "bear", "rabbit", "horse", "unicorn":
            raw = quadruped(kind, color: color, accent: accent)
        case "dragon": raw = dragon(color: color, accent: accent)
        case "dinosaur": raw = dinosaur(color: color, accent: accent)
        case "knight", "wizard", "princess", "ninja", "astronaut", "girl", "boy", "people", "robot":
            raw = humanoid(kind, color: color, accent: accent, seed: seed)
        case "bird": raw = bird(color: color, accent: accent)
        case "butterfly": raw = butterfly(color: color, accent: accent)
        case "fish", "whale", "dolphin", "shark": raw = swimmer(kind, color: color, accent: accent)
        case "penguin": raw = penguin(color: color, accent: accent)
        case "frog": raw = frog(color: color, accent: accent)
        case "turtle": raw = turtle(color: color, accent: accent)
        case "slime": raw = slime(color: color)
        case "ghost": raw = ghost(color: color)
        case "monster": raw = monster(color: color, accent: accent)
        case "train": raw = train(color: color, accent: accent)
        case "bicycle", "motorcycle": raw = twoWheeler(kind, color: color, accent: accent)
        case "submarine": raw = submarine(color: color, accent: accent)
        case "balloon": raw = balloon(color: color)
        case "ball": raw = ball(color: color, accent: accent)
        case "kite": raw = kite(color: color, accent: accent)
        case "star": raw = star(color: color)
        case "planet": raw = planet(color: color, accent: accent)
        default:
            raw = designed(kind, color: color, accent: accent) ?? blob(kind, color: color)
        }
        return fitted(raw, height: Float(info.height), length: Float(info.length), kind: kind)
    }

    /// Scales a rig to the nominal height (or length for long, low things) of its kind.
    public static func fitted(_ rig: VideoRig, height: Float, length: Float, kind: String) -> VideoRig {
        guard rig.height > 1e-4 else { return rig }
        var s: Float = height / rig.height
        if rig.length * s > length * 1.6 && rig.length > 1e-4 { s = length * 1.3 / rig.length }
        var out = rig
        out.parts = rig.parts.map { p in
            var q = p
            q.position = p.position * s
            q.size = p.size * s
            return q
        }
        out.joints = rig.joints.map { j in
            var k = j
            k.pivot = j.pivot * s
            return k
        }
        out.height = rig.height * s
        out.length = rig.length * s
        return out
    }

    // MARK: Animals

    public static func quadruped(_ kind: String, color: String, accent: String) -> VideoRig {
        var k = RigBuilder(main: color, accent: accent, unit: 1)
        // Proportions in units of body length.
        var legLen: Float = 0.42
        var bodyH: Float = 0.36
        var bodyL: Float = 1.0
        var headR: Float = 0.26
        var neck: Float = 0.12
        var legT: Float = 0.12
        switch kind {
        case "horse", "unicorn":
            legLen = 0.75; bodyH = 0.42; headR = 0.2; neck = 0.42; legT = 0.11
        case "bear":
            legLen = 0.38; bodyH = 0.55; headR = 0.27; neck = 0.05; legT = 0.2
        case "rabbit":
            legLen = 0.2; bodyH = 0.5; bodyL = 0.75; headR = 0.27; neck = 0.04; legT = 0.13
        case "cat":
            legLen = 0.38; bodyH = 0.32; headR = 0.27; neck = 0.08; legT = 0.1
        case "fox":
            legLen = 0.36; bodyH = 0.32; headR = 0.24; neck = 0.1; legT = 0.09
        default:
            break
        }
        let belly: Float = legLen
        let bodyY: Float = belly + bodyH / 2
        let body = SIMD3<Float>(0, bodyY, 0)
        // A capsule's long axis is its y size; turned 90° about z it lies along x.
        if kind == "rabbit" {
            k.add("body", "sphere", body, SIMD3(bodyL, bodyH, bodyH * 0.9), color: color)
        } else {
            k.add("body", "capsule", body, SIMD3(bodyH, bodyL, bodyH * 0.92), rot: SIMD3(0, 0, 90), color: color)
        }
        k.add("belly", "sphere", body + SIMD3(0.02, -bodyH * 0.18, 0), SIMD3(bodyL * 0.62, bodyH * 0.6, bodyH * 0.8), color: accent)
        // Head on a neck, raised for horses.
        let headC = SIMD3<Float>(bodyL * 0.5 + headR * 0.55, bodyY + bodyH * 0.35 + neck, 0)
        k.joint("head", .head, at: SIMD3(bodyL * 0.42, bodyY + bodyH * 0.25, 0), amplitude: 6)
        if neck > 0.2 {
            k.limb("neck", from: SIMD3(bodyL * 0.4, bodyY + bodyH * 0.1, 0), to: headC - SIMD3(headR * 0.3, headR * 0.2, 0), thickness: headR * 1.2,
                   color: color, joint: "head")
        }
        let longHead: Bool = kind == "horse" || kind == "unicorn"
        k.add("head", "sphere", headC, longHead ? SIMD3(headR * 2.6, headR * 1.7, headR * 1.6) : SIMD3(headR * 2, headR * 1.85, headR * 2),
              color: color, joint: "head")
        // Muzzle and nose.
        let snoutLen: Float = kind == "dog" || kind == "fox" ? 0.55 : (longHead ? 0.9 : (kind == "bear" ? 0.5 : 0.3))
        let snout = headC + SIMD3(headR * (0.75 + snoutLen * 0.4), -headR * 0.28, 0)
        k.add("muzzle", "sphere", snout, SIMD3(headR * (0.7 + snoutLen), headR * 0.8, headR * 0.95), color: kind == "fox" ? "#FFFFFF" : accent, joint: "head")
        k.add("nose", "sphere", snout + SIMD3(headR * (0.35 + snoutLen * 0.5), headR * 0.18, 0), SIMD3(headR * 0.3, headR * 0.24, headR * 0.34),
              color: "#2A2026", joint: "head")
        k.eyes(head: headC + SIMD3(longHead ? headR * 0.35 : 0, 0, 0), r: headR, spread: longHead ? 0.55 : 0.42)
        // Ears.
        for side in [Float(-1), 1] {
            let base = headC + SIMD3(-headR * 0.15, headR * 0.75, side * headR * 0.55)
            switch kind {
            case "cat", "fox":
                k.add("ear", "cone", base + SIMD3(0, headR * 0.3, 0), SIMD3(headR * 0.7, headR * 0.8, headR * 0.45), rot: SIMD3(side * -12, 0, 0),
                      color: color, joint: "head")
                k.add("inner ear", "cone", base + SIMD3(headR * 0.12, headR * 0.26, 0), SIMD3(headR * 0.38, headR * 0.5, headR * 0.2),
                      rot: SIMD3(side * -12, 0, 0), color: "#F2A0B0", joint: "head")
            case "rabbit":
                k.add("ear", "capsule", base + SIMD3(-headR * 0.1, headR * 0.95, 0), SIMD3(headR * 0.45, headR * 1.9, headR * 0.26),
                      rot: SIMD3(side * -8, 0, 8), color: color, joint: "head")
                k.add("inner ear", "capsule", base + SIMD3(-headR * 0.02, headR * 0.95, 0), SIMD3(headR * 0.24, headR * 1.5, headR * 0.12),
                      rot: SIMD3(side * -8, 0, 8), color: "#F2A0B0", joint: "head")
            case "bear":
                k.add("ear", "sphere", base + SIMD3(0, headR * 0.05, 0), SIMD3(headR * 0.55, headR * 0.55, headR * 0.3), color: color, joint: "head")
            case "dog":
                k.add("ear", "capsule", base + SIMD3(-headR * 0.1, -headR * 0.35, side * headR * 0.2), SIMD3(headR * 0.5, headR * 1.1, headR * 0.2),
                      rot: SIMD3(side * 15, 0, -10), color: accent == color ? "#7A5236" : accent, joint: "head")
            default:
                k.add("ear", "cone", base + SIMD3(0, headR * 0.25, 0), SIMD3(headR * 0.4, headR * 0.7, headR * 0.3), color: color, joint: "head")
            }
        }
        if kind == "unicorn" {
            k.add("horn", "cone", headC + SIMD3(headR * 0.5, headR * 1.25, 0), SIMD3(headR * 0.3, headR * 1.3, headR * 0.3), rot: SIMD3(0, 0, -25),
                  color: "#F2C14E", material: "metal", joint: "head")
        }
        if longHead {
            k.add("mane", "roundedCube", SIMD3(bodyL * 0.45, bodyY + bodyH * 0.55 + neck * 0.5, 0), SIMD3(headR * 1.6, neck + headR, headR * 0.35),
                  rot: SIMD3(0, 0, -35), color: kind == "unicorn" ? "#F28CC8" : "#3A2A22", param: 0.6, joint: "head")
        }
        // Legs: diagonal pairs move together (a trot).
        let hipX: Float = bodyL * 0.36
        let legZ: Float = bodyH * 0.3
        let names: [(String, Float, Float, Float)] = [("legFL", hipX, -legZ, 0), ("legFR", hipX, legZ, 0.5), ("legBL", -hipX, -legZ, 0.5), ("legBR", -hipX, legZ, 0)]
        for (name, x, z, phase) in names {
            let top = SIMD3<Float>(x, belly + bodyH * 0.2, z)
            k.joint(name, .leg, at: top, phase: phase, amplitude: kind == "rabbit" ? 35 : 28)
            k.limb(name, from: top, to: SIMD3(x, legT * 0.5, z), thickness: legT, color: color, joint: name)
            k.add("paw", "sphere", SIMD3(x + legT * 0.2, legT * 0.32, z), SIMD3(legT * 1.4, legT * 0.7, legT * 1.15),
                  color: longHead ? "#2A2026" : accent, joint: name)
        }
        // Tail.
        let tailBase = SIMD3<Float>(-bodyL * 0.5, bodyY + bodyH * 0.15, 0)
        k.joint("tail", .tail, at: tailBase, axis: SIMD3(0, 1, 0), amplitude: kind == "dog" ? 30 : 15)
        switch kind {
        case "cat":
            k.limb("tail", from: tailBase, to: tailBase + SIMD3(-0.25, 0.42, 0), thickness: 0.07, color: color, joint: "tail")
        case "dog":
            k.limb("tail", from: tailBase, to: tailBase + SIMD3(-0.2, 0.25, 0), thickness: 0.08, color: color, joint: "tail")
        case "fox":
            k.add("tail", "sphere", tailBase + SIMD3(-0.28, 0.02, 0), SIMD3(0.55, 0.22, 0.22), rot: SIMD3(0, 0, 18), color: color, joint: "tail")
            k.add("tail tip", "sphere", tailBase + SIMD3(-0.52, 0.09, 0), SIMD3(0.18, 0.15, 0.15), color: "#FFFFFF", joint: "tail")
        case "rabbit":
            k.add("tail", "sphere", tailBase + SIMD3(-0.02, 0.0, 0), SIMD3(0.16, 0.16, 0.16), color: "#FFFFFF", joint: "tail")
        case "bear":
            k.add("tail", "sphere", tailBase, SIMD3(0.1, 0.1, 0.1), color: color, joint: "tail")
        default:
            k.limb("tail", from: tailBase, to: tailBase + SIMD3(-0.25, -0.35, 0), thickness: 0.1,
                   color: kind == "unicorn" ? "#F28CC8" : "#3A2A22", joint: "tail")
        }
        return k.rig(kind: kind)
    }

    public static func dragon(color: String, accent: String) -> VideoRig {
        var r = quadruped("dog", color: color, accent: accent)
        var k = RigBuilder(main: color, accent: accent, unit: 1)
        k.parts = r.parts.filter { $0.name != "ear" }
        k.partJoints = []
        for (i, p) in r.parts.enumerated() where p.name != "ear" { k.partJoints.append(r.partJoints[i]) }
        k.joints = r.joints
        let headTop: Float = (r.joint("head")?.pivot.y ?? 0.8) + 0.42
        for side in [Float(-1), 1] {
            k.add("horn", "cone", SIMD3(0.6, headTop, side * 0.1), SIMD3(0.07, 0.22, 0.07), rot: SIMD3(side * -15, 0, 30), color: "#F4E3C1", joint: "head")
            let pivot = SIMD3<Float>(0.1, 0.68, side * 0.16)
            k.joint(side < 0 ? "wingL" : "wingR", .wing, at: pivot, axis: SIMD3(1, 0, 0), phase: 0, amplitude: 50)
            let wingName: String = side < 0 ? "wingL" : "wingR"
            k.add("wing bone", "capsule", pivot + SIMD3(-0.05, 0.12, side * 0.38), SIMD3(0.05, 0.8, 0.05), rot: SIMD3(side * 70, 0, 0), color: color, joint: wingName)
            // A 3-sided prism flattened in y is a triangle; its point faces -z, so the right
            // wing turns half round to point outward.
            k.add("wing", "prism", pivot + SIMD3(-0.12, 0.08, side * 0.42), SIMD3(0.62, 0.03, 0.8), rot: SIMD3(0, side < 0 ? 0 : 180, 0), color: accent,
                  param: 3, joint: wingName)
            k.add("wing", "prism", pivot + SIMD3(-0.34, 0.06, side * 0.3), SIMD3(0.4, 0.028, 0.56), rot: SIMD3(0, side < 0 ? 0 : 180, 0), color: accent,
                  param: 3, joint: wingName)
        }
        for i in 0..<4 {
            k.add("spike", "cone", SIMD3(0.3 - Float(i) * 0.2, 0.82, 0), SIMD3(0.08, 0.14, 0.05), color: accent, joint: "body")
        }
        r = k.rig(kind: "dragon")
        return r
    }

    public static func dinosaur(color: String, accent: String) -> VideoRig {
        var k = RigBuilder(main: color, accent: accent, unit: 1)
        let hipY: Float = 0.45
        k.add("body", "sphere", SIMD3(0, hipY + 0.18, 0), SIMD3(0.75, 0.42, 0.42), rot: SIMD3(0, 0, -15), color: color)
        k.add("belly", "sphere", SIMD3(0.06, hipY + 0.1, 0), SIMD3(0.5, 0.28, 0.36), rot: SIMD3(0, 0, -15), color: accent)
        k.joint("head", .head, at: SIMD3(0.3, hipY + 0.38, 0), amplitude: 10)
        let headC = SIMD3<Float>(0.52, hipY + 0.55, 0)
        k.add("head", "sphere", headC, SIMD3(0.46, 0.27, 0.27), color: color, joint: "head")
        k.add("snout", "sphere", headC + SIMD3(0.16, -0.03, 0), SIMD3(0.24, 0.18, 0.2), color: color, joint: "head")
        k.joint("jaw", .jaw, at: headC + SIMD3(-0.12, -0.08, 0), amplitude: 14)
        k.add("jaw", "sphere", headC + SIMD3(0.08, -0.11, 0), SIMD3(0.36, 0.1, 0.2), color: accent, joint: "jaw")
        k.eyes(head: headC + SIMD3(-0.02, 0.05, 0), r: 0.11, spread: 0.9)
        k.limb("neck", from: SIMD3(0.25, hipY + 0.3, 0), to: headC - SIMD3(0.12, 0.05, 0), thickness: 0.2, color: color, joint: "head")
        for side in [Float(-1), 1] {
            let leg: String = side < 0 ? "legL" : "legR"
            let top = SIMD3<Float>(-0.05, hipY + 0.1, side * 0.15)
            k.joint(leg, .leg, at: top, phase: side < 0 ? 0 : 0.5, amplitude: 25)
            k.limb(leg, from: top, to: SIMD3(0, 0.07, side * 0.15), thickness: 0.17, color: color, joint: leg)
            k.add("foot", "roundedCube", SIMD3(0.06, 0.04, side * 0.15), SIMD3(0.2, 0.08, 0.12), color: color, param: 0.5, joint: leg)
            let arm: String = side < 0 ? "armL" : "armR"
            k.joint(arm, .arm, at: SIMD3(0.25, hipY + 0.22, side * 0.14), phase: side < 0 ? 0.5 : 0, amplitude: 20)
            k.limb(arm, from: SIMD3(0.25, hipY + 0.22, side * 0.14), to: SIMD3(0.34, hipY + 0.1, side * 0.15), thickness: 0.06, color: color, joint: arm)
        }
        let tailBase = SIMD3<Float>(-0.3, hipY + 0.15, 0)
        k.joint("tail", .tail, at: tailBase, axis: SIMD3(0, 1, 0), amplitude: 14)
        k.add("tail", "cone", tailBase + SIMD3(-0.35, -0.05, 0), SIMD3(0.24, 0.8, 0.24), rot: SIMD3(0, 0, 80), color: color, joint: "tail")
        for i in 0..<5 {
            k.add("plate", "cone", SIMD3(0.15 - Float(i) * 0.14, hipY + 0.42 - Float(i) * 0.03, 0), SIMD3(0.08, 0.1, 0.04), color: accent)
        }
        return k.rig(kind: "dinosaur")
    }

    public static func bird(color: String, accent: String) -> VideoRig {
        var k = RigBuilder(main: color, accent: accent, unit: 1)
        k.add("body", "sphere", SIMD3(0, 0.45, 0), SIMD3(0.7, 0.5, 0.48), rot: SIMD3(0, 0, 12), color: color)
        k.add("belly", "sphere", SIMD3(0.08, 0.38, 0), SIMD3(0.45, 0.36, 0.38), color: accent)
        k.joint("head", .head, at: SIMD3(0.22, 0.62, 0), amplitude: 10)
        let headC = SIMD3<Float>(0.32, 0.78, 0)
        k.add("head", "sphere", headC, SIMD3(0.38, 0.36, 0.36), color: color, joint: "head")
        k.add("beak", "cone", headC + SIMD3(0.24, -0.03, 0), SIMD3(0.12, 0.2, 0.12), rot: SIMD3(0, 0, -90), color: "#F2A63A", joint: "head")
        k.eyes(head: headC, r: 0.18, spread: 0.55, size: 0.3)
        for side in [Float(-1), 1] {
            let name: String = side < 0 ? "wingL" : "wingR"
            let pivot = SIMD3<Float>(0.02, 0.58, side * 0.2)
            k.joint(name, .wing, at: pivot, axis: SIMD3(1, 0, 0), amplitude: 55)
            k.add("wing", "sphere", pivot + SIMD3(-0.08, 0, side * 0.26), SIMD3(0.42, 0.06, 0.55), rot: SIMD3(0, side * 10, 0), color: color, joint: name)
            let leg: String = side < 0 ? "legL" : "legR"
            k.joint(leg, .leg, at: SIMD3(0, 0.25, side * 0.08), phase: side < 0 ? 0 : 0.5, amplitude: 20)
            k.limb(leg, from: SIMD3(0, 0.25, side * 0.08), to: SIMD3(0.02, 0.02, side * 0.08), thickness: 0.035, color: "#F2A63A", joint: leg)
        }
        k.joint("tail", .tail, at: SIMD3(-0.3, 0.45, 0), axis: SIMD3(0, 0, 1), amplitude: 10)
        k.add("tail", "wedge", SIMD3(-0.42, 0.48, 0), SIMD3(0.3, 0.05, 0.25), rot: SIMD3(0, 0, 15), color: color, joint: "tail")
        return k.rig(kind: "bird")
    }

    public static func butterfly(color: String, accent: String) -> VideoRig {
        var k = RigBuilder(main: color, accent: accent, unit: 1)
        k.add("body", "capsule", SIMD3(0, 0.5, 0), SIMD3(0.12, 0.7, 0.12), rot: SIMD3(0, 0, 90), color: "#2A2026")
        k.add("head", "sphere", SIMD3(0.38, 0.5, 0), SIMD3(0.14, 0.14, 0.14), color: "#2A2026")
        for side in [Float(-1), 1] {
            let name: String = side < 0 ? "wingL" : "wingR"
            k.joint(name, .wing, at: SIMD3(0, 0.52, side * 0.04), axis: SIMD3(1, 0, 0), amplitude: 65)
            k.add("wing", "sphere", SIMD3(0.1, 0.55, side * 0.42), SIMD3(0.55, 0.03, 0.7), rot: SIMD3(0, side * -20, 0), color: color, joint: name)
            k.add("wing", "sphere", SIMD3(-0.18, 0.52, side * 0.32), SIMD3(0.38, 0.03, 0.5), rot: SIMD3(0, side * 25, 0), color: accent, joint: name)
            k.add("wing spot", "sphere", SIMD3(0.12, 0.57, side * 0.48), SIMD3(0.16, 0.035, 0.16), color: "#FFFFFF", joint: name)
            k.add("antenna", "capsule", SIMD3(0.5, 0.62, side * 0.05), SIMD3(0.02, 0.25, 0.02), rot: SIMD3(0, 0, -40), color: "#2A2026")
        }
        return k.rig(kind: "butterfly")
    }

    public static func swimmer(_ kind: String, color: String, accent: String) -> VideoRig {
        var k = RigBuilder(main: color, accent: accent, unit: 1)
        let longBody: Bool = kind != "fish"
        let bodyL: Float = longBody ? 1.0 : 0.8
        let bodyH: Float = kind == "whale" ? 0.36 : (kind == "fish" ? 0.5 : 0.28)
        let y: Float = 0.5
        k.add("body", "sphere", SIMD3(0, y, 0), SIMD3(bodyL, bodyH, bodyH * 0.8), color: color)
        if kind != "fish" {
            k.add("belly", "sphere", SIMD3(0.04, y - bodyH * 0.15, 0), SIMD3(bodyL * 0.8, bodyH * 0.7, bodyH * 0.7), color: kind == "whale" ? "#DDE6EE" : "#F2F4F6")
        }
        if kind == "dolphin" {
            k.add("beak", "capsule", SIMD3(bodyL * 0.52, y - 0.04, 0), SIMD3(0.08, 0.2, 0.08), rot: SIMD3(0, 0, 90), color: color)
        }
        k.eyes(head: SIMD3(bodyL * 0.3, y + bodyH * 0.05, 0), r: bodyH * 0.45, spread: 0.85, size: kind == "fish" ? 0.35 : 0.18, joint: "body")
        // Tail fin swings side to side.
        k.joint("tail", .fin, at: SIMD3(-bodyL * 0.42, y, 0), axis: SIMD3(0, 1, 0), amplitude: 22)
        if kind == "fish" {
            k.add("tail fin", "cone", SIMD3(-bodyL * 0.58, y, 0), SIMD3(0.42, 0.3, 0.06), rot: SIMD3(0, 0, -90), color: accent, joint: "tail")
        } else {
            // Whales and dolphins have flukes (horizontal), sharks a tall tail.
            let fluke: SIMD3<Float> = kind == "shark" ? SIMD3(0.06, 0.45, 0.06) : SIMD3(0.18, 0.04, 0.42)
            k.add("tail fin", kind == "shark" ? "cone" : "sphere", SIMD3(-bodyL * 0.6, y + (kind == "shark" ? 0.1 : 0), 0), fluke,
                  rot: kind == "shark" ? SIMD3(0, 0, 30) : .zero, color: color, joint: "tail")
        }
        let dorsal: Float = kind == "shark" ? 0.3 : (kind == "dolphin" ? 0.18 : 0.08)
        if kind != "whale" {
            k.add("dorsal fin", "cone", SIMD3(-0.02, y + bodyH * 0.5 + dorsal * 0.35, 0), SIMD3(dorsal * 0.9, dorsal, 0.04), rot: SIMD3(0, 0, 25),
                  color: kind == "fish" ? accent : color)
        }
        for side in [Float(-1), 1] {
            k.add("side fin", "sphere", SIMD3(bodyL * 0.1, y - bodyH * 0.25, side * bodyH * 0.42), SIMD3(0.2, 0.03, 0.12), rot: SIMD3(side * 25, 0, -20),
                  color: kind == "fish" ? accent : color)
        }
        if kind == "fish" {
            for i in 0..<2 {
                k.add("stripe", "sphere", SIMD3(-0.05 + Float(i) * 0.18, y, 0), SIMD3(0.06, bodyH * 0.92, bodyH * 0.76), color: "#FFFFFF")
            }
        }
        return k.rig(kind: kind)
    }

    public static func penguin(color: String, accent: String) -> VideoRig {
        var k = RigBuilder(main: color, accent: accent, unit: 1)
        let dark: String = color.lowercased() == "#ffffff" ? "#1E2230" : color
        k.add("body", "sphere", SIMD3(0, 0.45, 0), SIMD3(0.58, 0.8, 0.55), color: dark)
        k.add("belly", "sphere", SIMD3(0.1, 0.42, 0), SIMD3(0.42, 0.66, 0.46), color: "#F6F6F2")
        k.joint("head", .head, at: SIMD3(0, 0.75, 0), amplitude: 8)
        k.add("head", "sphere", SIMD3(0.02, 0.9, 0), SIMD3(0.42, 0.38, 0.4), color: dark, joint: "head")
        k.add("face", "sphere", SIMD3(0.1, 0.88, 0), SIMD3(0.3, 0.26, 0.32), color: "#F6F6F2", joint: "head")
        k.add("beak", "cone", SIMD3(0.27, 0.86, 0), SIMD3(0.09, 0.14, 0.09), rot: SIMD3(0, 0, -90), color: "#F2A63A", joint: "head")
        k.eyes(head: SIMD3(0.04, 0.92, 0), r: 0.2, spread: 0.45, size: 0.22)
        for side in [Float(-1), 1] {
            let arm: String = side < 0 ? "armL" : "armR"
            k.joint(arm, .wing, at: SIMD3(0, 0.62, side * 0.27), axis: SIMD3(1, 0, 0), amplitude: 25)
            k.add("flipper", "sphere", SIMD3(-0.02, 0.45, side * 0.3), SIMD3(0.14, 0.4, 0.05), rot: SIMD3(side * 12, 0, 0), color: dark, joint: arm)
            let leg: String = side < 0 ? "legL" : "legR"
            k.joint(leg, .leg, at: SIMD3(0, 0.1, side * 0.12), phase: side < 0 ? 0 : 0.5, amplitude: 12)
            k.add("foot", "roundedCube", SIMD3(0.08, 0.025, side * 0.12), SIMD3(0.18, 0.05, 0.12), color: "#F2A63A", param: 0.5, joint: leg)
        }
        return k.rig(kind: "penguin")
    }

    public static func frog(color: String, accent: String) -> VideoRig {
        var k = RigBuilder(main: color, accent: accent, unit: 1)
        k.add("body", "sphere", SIMD3(0, 0.35, 0), SIMD3(0.9, 0.55, 0.8), rot: SIMD3(0, 0, 15), color: color)
        k.add("belly", "sphere", SIMD3(0.12, 0.28, 0), SIMD3(0.6, 0.38, 0.6), color: accent)
        for side in [Float(-1), 1] {
            k.add("eye bump", "sphere", SIMD3(0.25, 0.66, side * 0.22), SIMD3(0.26, 0.26, 0.26), color: color, joint: "body")
            k.add("eye", "sphere", SIMD3(0.33, 0.7, side * 0.22), SIMD3(0.13, 0.15, 0.13), color: "#1B1B24", material: "glass")
            k.add("eye shine", "sphere", SIMD3(0.38, 0.73, side * 0.22), SIMD3(0.05, 0.05, 0.05), color: "#FFFFFF", material: "emissive")
            let back: String = side < 0 ? "legBL" : "legBR"
            k.joint(back, .leg, at: SIMD3(-0.25, 0.25, side * 0.3), phase: 0, amplitude: 35)
            k.add("thigh", "sphere", SIMD3(-0.25, 0.2, side * 0.36), SIMD3(0.42, 0.22, 0.2), rot: SIMD3(0, 0, -20), color: color, joint: back)
            k.add("foot", "sphere", SIMD3(-0.05, 0.04, side * 0.4), SIMD3(0.3, 0.06, 0.18), color: color, joint: back)
            let front: String = side < 0 ? "legFL" : "legFR"
            k.joint(front, .leg, at: SIMD3(0.25, 0.22, side * 0.25), phase: 0.5, amplitude: 15)
            k.limb(front, from: SIMD3(0.25, 0.22, side * 0.25), to: SIMD3(0.32, 0.03, side * 0.3), thickness: 0.09, color: color, joint: front)
        }
        k.add("mouth", "capsule", SIMD3(0.43, 0.36, 0), SIMD3(0.025, 0.46, 0.025), rot: SIMD3(90, 0, 0), color: "#2A2026")
        return k.rig(kind: "frog")
    }

    public static func turtle(color: String, accent: String) -> VideoRig {
        var k = RigBuilder(main: color, accent: accent, unit: 1)
        // Every shape is centred in its box: the dome's flat face sits at y = 0.1.
        k.add("shell", "hemisphere", SIMD3(0, 0.35, 0), SIMD3(0.9, 0.5, 0.75), color: color)
        k.add("shell rim", "cylinder", SIMD3(0, 0.12, 0), SIMD3(0.94, 0.05, 0.79), color: accent)
        for i in 0..<3 {
            let x: Float = -0.2 + Float(i) * 0.2
            let dome: Float = 0.1 + 0.5 * (Swift.max(0, 1 - (x / 0.45) * (x / 0.45))).squareRoot()
            k.add("shell plate", "hemisphere", SIMD3(x, dome - 0.01, 0), SIMD3(0.18, 0.08, 0.2), color: accent)
        }
        k.joint("head", .head, at: SIMD3(0.4, 0.22, 0), amplitude: 10)
        k.add("head", "sphere", SIMD3(0.56, 0.28, 0), SIMD3(0.26, 0.22, 0.22), color: "#8CB86A", joint: "head")
        k.eyes(head: SIMD3(0.56, 0.3, 0), r: 0.12, spread: 0.7, size: 0.3)
        for (name, x, z, phase) in [("legFL", Float(0.3), Float(-0.3), Float(0)), ("legFR", 0.3, 0.3, 0.5), ("legBL", -0.3, -0.3, 0.5), ("legBR", -0.3, 0.3, 0)] {
            k.joint(name, .leg, at: SIMD3(x, 0.15, z), phase: phase, amplitude: 20)
            k.add("leg", "sphere", SIMD3(x, 0.07, z * 1.1), SIMD3(0.2, 0.14, 0.16), color: "#8CB86A", joint: name)
        }
        return k.rig(kind: "turtle")
    }

    public static func slime(color: String) -> VideoRig {
        var k = RigBuilder(main: color, accent: color, unit: 1)
        k.add("body", "hemisphere", SIMD3(0, 0.425, 0), SIMD3(1.0, 0.85, 1.0), color: color, material: "glass")
        k.add("core", "sphere", SIMD3(0, 0.25, 0), SIMD3(0.6, 0.4, 0.6), color: color)
        k.add("shine", "sphere", SIMD3(0.18, 0.6, -0.2), SIMD3(0.18, 0.1, 0.12), color: "#FFFFFF", material: "emissive")
        k.eyes(head: SIMD3(0.1, 0.42, 0), r: 0.38, spread: 0.5, size: 0.3, joint: "body")
        return k.rig(kind: "slime")
    }

    public static func ghost(color: String) -> VideoRig {
        var k = RigBuilder(main: color, accent: color, unit: 1)
        let sheet: String = color.lowercased() == "#ffffff" ? "#F4F6FA" : color
        k.add("head", "sphere", SIMD3(0, 0.75, 0), SIMD3(0.6, 0.6, 0.6), color: sheet, material: "glass")
        k.add("body", "frustum", SIMD3(0, 0.38, 0), SIMD3(0.6, 0.6, 0.6), color: sheet, material: "glass", param: 0.75)
        for i in 0..<4 {
            let a: Float = Float(i) / 4 * 2 * Float.pi
            k.add("hem", "sphere", SIMD3(cosf(a) * 0.3, 0.1, sinf(a) * 0.3), SIMD3(0.2, 0.2, 0.2), color: sheet, material: "glass")
        }
        k.eyes(head: SIMD3(0, 0.78, 0), r: 0.3, spread: 0.4, size: 0.28, joint: "body")
        for side in [Float(-1), 1] {
            let arm: String = side < 0 ? "armL" : "armR"
            k.joint(arm, .arm, at: SIMD3(0, 0.6, side * 0.28), axis: SIMD3(1, 0, 0), phase: side < 0 ? 0 : 0.5, amplitude: 20)
            k.add("arm", "capsule", SIMD3(0.02, 0.5, side * 0.36), SIMD3(0.12, 0.3, 0.12), rot: SIMD3(side * 30, 0, 0), color: sheet, material: "glass", joint: arm)
        }
        return k.rig(kind: "ghost")
    }

    public static func monster(color: String, accent: String) -> VideoRig {
        var k = RigBuilder(main: color, accent: accent, unit: 1)
        k.add("body", "sphere", SIMD3(0, 0.55, 0), SIMD3(0.8, 0.85, 0.75), color: color)
        k.add("belly", "sphere", SIMD3(0.18, 0.5, 0), SIMD3(0.5, 0.55, 0.55), color: accent)
        k.add("mouth", "sphere", SIMD3(0.36, 0.62, 0), SIMD3(0.12, 0.14, 0.36), color: "#3A1022")
        for side in [Float(-1), 1] {
            k.add("tooth", "cone", SIMD3(0.4, 0.66, side * 0.1), SIMD3(0.05, 0.08, 0.05), rot: SIMD3(180, 0, 0), color: "#FFFFFF")
            k.add("horn", "cone", SIMD3(0.05, 1.02, side * 0.24), SIMD3(0.12, 0.28, 0.12), rot: SIMD3(side * -25, 0, 0), color: "#F4E3C1")
            let arm: String = side < 0 ? "armL" : "armR"
            k.joint(arm, .arm, at: SIMD3(0.05, 0.7, side * 0.38), phase: side < 0 ? 0.5 : 0, amplitude: 30)
            k.limb(arm, from: SIMD3(0.05, 0.7, side * 0.38), to: SIMD3(0.12, 0.38, side * 0.48), thickness: 0.14, color: color, joint: arm)
            let leg: String = side < 0 ? "legL" : "legR"
            k.joint(leg, .leg, at: SIMD3(0, 0.25, side * 0.18), phase: side < 0 ? 0 : 0.5, amplitude: 22)
            k.limb(leg, from: SIMD3(0, 0.25, side * 0.18), to: SIMD3(0.02, 0.06, side * 0.2), thickness: 0.16, color: color, joint: leg)
        }
        k.eyes(head: SIMD3(0.05, 0.86, 0), r: 0.28, spread: 0.45, size: 0.34, joint: "body")
        return k.rig(kind: "monster")
    }

    // MARK: People

    public static let skinTones: [String] = ["#F6D2B8", "#E8B896", "#C98E68", "#9C6644", "#F2C9A0"]
    public static let hairTones: [String] = ["#2A1E1A", "#5A3A26", "#C98E4A", "#E9C46A", "#1C1C24", "#8C3B2E"]

    public static func humanoid(_ kind: String, color: String, accent: String, seed: UInt64) -> VideoRig {
        var k = RigBuilder(main: color, accent: accent, unit: 1)
        var rng = VideoRandom(seed &+ 101)
        let robot: Bool = kind == "robot"
        let skin: String = robot ? "#B8C2CC" : (kind == "astronaut" ? "#F6D2B8" : rng.pick(skinTones))
        let hair: String = rng.pick(hairTones)
        let girl: Bool = kind == "girl" || kind == "princess" || (kind == "people" && rng.chance(0.5))
        // Friendly cartoon proportions: a big head on a short body (height 1).
        let hipY: Float = 0.36
        let shoulderY: Float = 0.62
        let headR: Float = robot ? 0.15 : 0.16
        let headC = SIMD3<Float>(0, shoulderY + headR + 0.06, 0)
        let torsoColor: String = kind == "knight" ? "#B8C2CC" : (kind == "ninja" ? "#2A2A36" : (kind == "astronaut" ? "#F2F4F6" : color))
        let metal: String = kind == "knight" || robot ? "metal" : "fabric"
        // Torso.
        if robot {
            k.add("body", "roundedCube", SIMD3(0, (hipY + shoulderY) / 2, 0), SIMD3(0.24, shoulderY - hipY + 0.05, 0.3), color: color, material: "metal", param: 0.3)
            k.add("chest light", "sphere", SIMD3(0.12, 0.52, 0), SIMD3(0.04, 0.06, 0.06), color: accent, material: "emissive")
        } else if kind == "wizard" || kind == "princess" {
            k.add("robe", "frustum", SIMD3(0, (shoulderY + 0.02) / 2, 0), SIMD3(0.34, shoulderY + 0.02, 0.34), color: color, material: "fabric", param: 0.35)
        } else {
            k.add("body", "capsule", SIMD3(0, (hipY + shoulderY) / 2 + 0.02, 0), SIMD3(0.2, shoulderY - hipY + 0.14, 0.27), color: torsoColor, material: metal)
            if girl && kind != "astronaut" && kind != "knight" && kind != "ninja" {
                k.add("skirt", "frustum", SIMD3(0, hipY + 0.02, 0), SIMD3(0.3, 0.14, 0.34), color: accent, material: "fabric", param: 0.55)
            } else {
                k.add("belt", "cylinder", SIMD3(0, hipY + 0.04, 0), SIMD3(0.21, 0.04, 0.28), color: kind == "knight" ? "#6B4A33" : accent)
            }
        }
        // Head.
        k.joint("head", .head, at: SIMD3(0, shoulderY + 0.02, 0), amplitude: 6)
        if robot {
            k.add("head", "roundedCube", headC, SIMD3(headR * 2, headR * 1.8, headR * 2), color: color, material: "metal", param: 0.35, joint: "head")
            k.add("visor", "roundedCube", headC + SIMD3(headR * 0.9, headR * 0.1, 0), SIMD3(0.04, headR * 0.6, headR * 1.6), color: accent,
                  material: "emissive", param: 0.5, joint: "head")
            k.add("antenna", "cylinder", headC + SIMD3(0, headR * 1.2, 0), SIMD3(0.015, headR * 0.6, 0.015), color: "#8A8F9C", joint: "head")
            k.add("antenna tip", "sphere", headC + SIMD3(0, headR * 1.55, 0), SIMD3(0.05, 0.05, 0.05), color: "#E04050", material: "emissive", joint: "head")
        } else {
            k.add("head", "sphere", headC, SIMD3(headR * 2, headR * 2.05, headR * 2), color: skin, joint: "head")
            k.eyes(head: headC + SIMD3(0, -headR * 0.05, 0), r: headR, spread: 0.36, up: 0, size: 0.24)
            // An open smile: a thin dome turned flat side up (a "D" seen from the front).
            k.add("smile", "hemisphere", headC + SIMD3(headR * 0.9, -headR * 0.42, 0), SIMD3(headR * 0.12, headR * 0.26, headR * 0.56), rot: SIMD3(0, 0, 180),
                  color: "#7A3A3A", joint: "head")
            switch kind {
            case "knight":
                // A closed helmet; its eye slit is a dark band around it at eye level.
                k.add("helmet", "sphere", headC + SIMD3(0, headR * 0.06, 0), SIMD3(headR * 2.2, headR * 2.2, headR * 2.2), color: "#C8CCD6",
                      material: "metal", joint: "head")
                k.add("visor slit", "torus", headC + SIMD3(0, headR * 0.02, 0), SIMD3(headR * 2.24, headR * 0.16, headR * 2.24), color: "#1B1B24", joint: "head")
                k.add("helmet ridge", "cube", headC + SIMD3(headR * 0.1, headR * 0.9, 0), SIMD3(headR * 1.5, headR * 0.3, 0.02), color: "#AEB4C0",
                      material: "metal", joint: "head")
                k.add("plume", "capsule", headC + SIMD3(-headR * 0.4, headR * 1.25, 0), SIMD3(0.08, headR * 1.1, 0.06), rot: SIMD3(0, 0, 40), color: accent,
                      joint: "head")
            case "wizard":
                k.add("hat", "cone", headC + SIMD3(-headR * 0.1, headR * 1.3, 0), SIMD3(headR * 2.2, headR * 2.6, headR * 2.2), rot: SIMD3(0, 0, 12),
                      color: color, material: "fabric", joint: "head")
                k.add("hat brim", "cylinder", headC + SIMD3(0, headR * 0.65, 0), SIMD3(headR * 3, 0.02, headR * 3), color: color, joint: "head")
                k.add("beard", "cone", headC + SIMD3(headR * 0.6, -headR * 1.0, 0), SIMD3(headR * 1.2, headR * 1.4, headR * 1.2), rot: SIMD3(180, 0, 0),
                      color: "#F2F2F2", joint: "head")
            case "princess":
                k.add("hair", "sphere", headC + SIMD3(-headR * 0.3, headR * 0.25, 0), SIMD3(headR * 2.2, headR * 2.1, headR * 2.25), color: hair, joint: "head")
                k.add("long hair", "capsule", headC + SIMD3(-headR * 0.8, -headR * 1.0, 0), SIMD3(headR * 0.7, headR * 2.2, headR * 1.8), color: hair, joint: "head")
                k.add("crown", "frustum", headC + SIMD3(-headR * 0.1, headR * 1.38, 0), SIMD3(headR * 1.1, headR * 0.45, headR * 1.1), color: "#F2C14E",
                      material: "metal", param: 1.25, joint: "head")
            case "ninja":
                k.add("hood", "sphere", headC + SIMD3(-headR * 0.05, headR * 0.05, 0), SIMD3(headR * 2.15, headR * 2.15, headR * 2.15), color: "#2A2A36",
                      material: "fabric", joint: "head")
                k.add("face band", "cube", headC + SIMD3(headR * 0.95, -headR * 0.02, 0), SIMD3(0.02, headR * 0.5, headR * 1.3), color: skin, joint: "head")
                k.add("headband", "torus", headC + SIMD3(0, headR * 0.45, 0), SIMD3(headR * 2.2, 0.03, headR * 2.2), color: "#E04050", joint: "head")
            case "astronaut":
                k.add("helmet", "sphere", headC, SIMD3(headR * 2.6, headR * 2.6, headR * 2.6), color: "#F2F4F6", material: "plastic", joint: "head")
                k.add("visor", "hemisphere", headC + SIMD3(headR * 0.7, 0, 0), SIMD3(headR * 1.6, headR * 0.8, headR * 1.8), rot: SIMD3(0, 0, -90),
                      color: "#2A4C7A", material: "glass", joint: "head")
                k.add("backpack", "roundedCube", SIMD3(-0.16, 0.5, 0), SIMD3(0.1, 0.24, 0.22), color: "#D8DCE2", param: 0.3)
            default:
                if girl {
                    k.add("hair", "sphere", headC + SIMD3(-headR * 0.3, headR * 0.25, 0), SIMD3(headR * 2.2, headR * 2.1, headR * 2.25), color: hair, joint: "head")
                    for side in [Float(-1), 1] {
                        k.add("pigtail", "sphere", headC + SIMD3(-headR * 0.5, -headR * 0.2, side * headR * 1.05), SIMD3(headR * 0.7, headR * 1.1, headR * 0.7),
                              color: hair, joint: "head")
                    }
                } else {
                    // A bowl cut above the eyes plus the back of the head.
                    k.add("hair", "hemisphere", headC + SIMD3(-headR * 0.1, headR * 0.61, 0), SIMD3(headR * 2.24, headR * 1.02, headR * 2.24), color: hair, joint: "head")
                    k.add("hair back", "sphere", headC + SIMD3(-headR * 0.38, -headR * 0.05, 0), SIMD3(headR * 1.5, headR * 1.7, headR * 1.95), color: hair, joint: "head")
                    if kind == "boy" && rng.chance(0.5) {
                        k.add("cap", "hemisphere", headC + SIMD3(-headR * 0.1, headR * 0.72, 0), SIMD3(headR * 2.32, headR * 1.0, headR * 2.32), color: accent, joint: "head")
                        k.add("cap peak", "cylinder", headC + SIMD3(headR * 1.05, headR * 0.24, 0), SIMD3(headR * 1.1, headR * 0.08, headR * 1.3), color: accent, joint: "head")
                    }
                }
            }
        }
        // Arms swing against the legs.
        for side in [Float(-1), 1] {
            let arm: String = side < 0 ? "armL" : "armR"
            let shoulder = SIMD3<Float>(0, shoulderY - 0.03, side * 0.16)
            k.joint(arm, .arm, at: shoulder, phase: side < 0 ? 0.5 : 0, amplitude: 32)
            let sleeve: String = robot ? "#8A8F9C" : (kind == "knight" ? "#C8CCD6" : torsoColor)
            k.limb(arm, from: shoulder, to: SIMD3(0.02, hipY + 0.04, side * 0.19), thickness: 0.07, color: sleeve, joint: arm)
            k.add("hand", "sphere", SIMD3(0.02, hipY + 0.01, side * 0.19), SIMD3(0.07, 0.07, 0.07), color: robot ? "#8A8F9C" : skin, joint: arm)
            let leg: String = side < 0 ? "legL" : "legR"
            let hip = SIMD3<Float>(0, hipY + 0.02, side * 0.07)
            k.joint(leg, .leg, at: hip, phase: side < 0 ? 0 : 0.5, amplitude: 30)
            let trousers: String = robot ? "#8A8F9C" : (kind == "knight" ? "#8A8F9C" : (kind == "ninja" ? "#2A2A36" : (kind == "astronaut" ? "#E8EAEE" : "#3A4A6A")))
            if kind != "wizard" && kind != "princess" {
                k.limb(leg, from: hip, to: SIMD3(0, 0.06, side * 0.07), thickness: 0.085, color: trousers, joint: leg)
            }
            k.add("shoe", "roundedCube", SIMD3(0.03, 0.03, side * 0.07), SIMD3(0.13, 0.06, 0.08), color: robot ? "#6A707C" : "#3A2A22", param: 0.5, joint: leg)
        }
        // Props in hand.
        switch kind {
        case "knight":
            k.add("sword", "cube", SIMD3(0.08, hipY + 0.22, 0.2), SIMD3(0.025, 0.42, 0.05), rot: SIMD3(0, 0, -20), color: "#E4E8EE", material: "chrome", joint: "armR")
            k.add("hilt", "cube", SIMD3(0.03, hipY + 0.03, 0.2), SIMD3(0.03, 0.03, 0.14), color: "#C9A227", material: "metal", joint: "armR")
            k.add("shield", "cylinder", SIMD3(0.08, hipY + 0.12, -0.24), SIMD3(0.26, 0.03, 0.26), rot: SIMD3(90, 0, 0), color: accent, joint: "armL")
        case "wizard":
            k.add("staff", "cylinder", SIMD3(0.06, hipY + 0.12, 0.21), SIMD3(0.025, 0.7, 0.025), color: "#7A5236", material: "wood", joint: "armR")
            k.add("staff gem", "sphere", SIMD3(0.06, hipY + 0.5, 0.21), SIMD3(0.07, 0.07, 0.07), color: accent, material: "emissive", joint: "armR")
        case "ninja":
            k.add("katana", "cube", SIMD3(-0.13, 0.55, 0), SIMD3(0.02, 0.5, 0.04), rot: SIMD3(0, 0, 35), color: "#2A2A36")
        default:
            break
        }
        return k.rig(kind: kind)
    }

    // MARK: Vehicles and things

    /// A model from the parametric design library, turned to face +x, with wheels and rotors as joints.
    public static func designed(_ kind: String, color: String, accent: String) -> VideoRig? {
        let colorName: String = colorWord(color)
        let brief: DesignBrief = DesignBrief.parse("\(colorName) \(kind)")
        guard let spec = DesignLibrary.build(brief) else { return nil }
        var k = RigBuilder(main: color, accent: accent, unit: 1)
        // Library models face +z; a quarter turn about y makes them face +x.
        let turn = EulerRotation(degrees: SIMD3(0, 90, 0))
        var minY: Float = .greatestFiniteMagnitude
        for p in spec.parts { minY = Swift.min(minY, p.bounds.min.y) }
        if !minY.isFinite { minY = 0 }
        var turned: [ModelSpec.Part] = []
        for part in spec.parts {
            var p = part
            p.position = turn.apply(part.position) - SIMD3(0, minY, 0)
            p.rotation.y += 90
            p.color = part.color == colorName ? color : hexColor(part.color)
            turned.append(p)
        }
        // Spinning groups: a helicopter's main rotor turns about a vertical axis through the
        // centre of its blades, a tail rotor and a propeller about their own hubs.
        func group(_ name: String) -> String? {
            if name.contains("tail rotor") { return "tailRotor" }
            if name.contains("rotor") || name.contains("propeller") { return kind == "helicopter" ? "mainRotor" : "propeller" }
            return nil
        }
        var centres: [String: SIMD3<Float>] = [:]
        var counts: [String: Float] = [:]
        for p in turned {
            guard let g = group(p.name.lowercased()) else { continue }
            centres[g] = (centres[g] ?? .zero) + p.position
            counts[g] = (counts[g] ?? 0) + 1
        }
        for g in ["mainRotor", "tailRotor", "propeller"] {
            guard let sum = centres[g], let n = counts[g], n > 0 else { continue }
            let axis: SIMD3<Float> = g == "mainRotor" ? SIMD3(0, 1, 0) : (g == "tailRotor" ? SIMD3(0, 0, 1) : SIMD3(1, 0, 0))
            k.joints.append(VideoRig.Joint(name: g, role: g == "mainRotor" ? .rotor : .propeller, pivot: sum / n, axis: axis, phase: 0, amplitude: 0))
        }
        var wheelIndex: Int = 0
        for p in turned {
            let name: String = p.name.lowercased()
            var joint: String = "body"
            if let g = group(name) {
                joint = g
            } else if name.contains("wheel") && !name.contains("spare") && !name.contains("arch") && !name.contains("well") {
                // Each wheel part turns about the axle through its own centre (now along z).
                joint = "wheel\(wheelIndex)"
                k.joints.append(VideoRig.Joint(name: joint, role: .wheel, pivot: p.position, axis: SIMD3(0, 0, 1), phase: 0, amplitude: 0))
                wheelIndex += 1
            }
            k.parts.append(p)
            k.partJoints.append(joint)
        }
        return k.rig(kind: kind)
    }

    /// A part colour as "#RRGGBB" (the design library names its colours).
    public static func hexColor(_ value: String) -> String {
        if value.hasPrefix("#") { return value }
        if let c = VColor.named(value) { return c.hexString }
        let compact: String = value.lowercased().replacingOccurrences(of: " ", with: "")
        if let c = VColor.named(compact) { return c.hexString }
        return "#8C8F96"
    }

    /// The nearest colour word the design library understands for a hex colour.
    public static func colorWord(_ hex: String) -> String {
        let c = VColor(hex: hex)
        var best: String = "white"
        var bestD: Double = 1e9
        for name in ["red", "orange", "yellow", "green", "blue", "purple", "pink", "white", "black", "gray", "brown"] {
            guard let v = VColor.named(name) else { continue }
            let d: Double = (c.r - v.r) * (c.r - v.r) + (c.g - v.g) * (c.g - v.g) + (c.b - v.b) * (c.b - v.b)
            if d < bestD {
                bestD = d
                best = name
            }
        }
        return best
    }

    public static func train(color: String, accent: String) -> VideoRig {
        var k = RigBuilder(main: color, accent: accent, unit: 1)
        k.add("boiler", "cylinder", SIMD3(0.25, 0.32, 0), SIMD3(0.22, 0.6, 0.22), rot: SIMD3(0, 0, 90), color: color, material: "paint")
        k.add("cab", "roundedCube", SIMD3(-0.18, 0.38, 0), SIMD3(0.28, 0.36, 0.3), color: color, material: "paint", param: 0.2)
        k.add("roof", "roundedCube", SIMD3(-0.18, 0.58, 0), SIMD3(0.34, 0.04, 0.34), color: accent, param: 0.3)
        k.add("window", "cube", SIMD3(-0.18, 0.44, 0.151), SIMD3(0.14, 0.1, 0.01), color: "#9FD8F0", material: "glass")
        k.add("chimney", "frustum", SIMD3(0.42, 0.5, 0), SIMD3(0.09, 0.14, 0.09), color: "#2A2A36", param: 1.4)
        k.add("cowcatcher", "wedge", SIMD3(0.6, 0.1, 0), SIMD3(0.1, 0.12, 0.26), rot: SIMD3(0, 180, 0), color: accent)
        k.add("chassis", "cube", SIMD3(0.05, 0.14, 0), SIMD3(0.95, 0.06, 0.26), color: "#2A2A36")
        for (i, x) in [Float(-0.25), 0.05, 0.35].enumerated() {
            for side in [Float(-1), 1] {
                let joint: String = "wheel\(i * 2 + (side < 0 ? 0 : 1))"
                k.joint(joint, .wheel, at: SIMD3(x, 0.09, side * 0.14))
                k.add("wheel", "cylinder", SIMD3(x, 0.09, side * 0.14), SIMD3(0.17, 0.04, 0.17), rot: SIMD3(90, 0, 0), color: "#E04050", joint: joint)
            }
        }
        // Two carriages behind.
        for c in 0..<2 {
            let x0: Float = -0.75 - Float(c) * 0.62
            k.add("carriage", "roundedCube", SIMD3(x0, 0.34, 0), SIMD3(0.56, 0.32, 0.3), color: c == 0 ? accent : color, material: "paint", param: 0.2)
            for w in 0..<3 {
                k.add("window", "cube", SIMD3(x0 - 0.17 + Float(w) * 0.17, 0.4, 0.151), SIMD3(0.1, 0.1, 0.01), color: "#9FD8F0", material: "glass")
            }
            for x in [x0 - 0.18, x0 + 0.18] {
                for side in [Float(-1), 1] {
                    let joint: String = "wheel\(k.joints.count)"
                    k.joint(joint, .wheel, at: SIMD3(x, 0.07, side * 0.14))
                    k.add("wheel", "cylinder", SIMD3(x, 0.07, side * 0.14), SIMD3(0.13, 0.04, 0.13), rot: SIMD3(90, 0, 0), color: "#2A2A36", joint: joint)
                }
            }
        }
        return k.rig(kind: "train")
    }

    public static func twoWheeler(_ kind: String, color: String, accent: String) -> VideoRig {
        var k = RigBuilder(main: color, accent: accent, unit: 1)
        let motor: Bool = kind == "motorcycle"
        let r: Float = motor ? 0.17 : 0.18
        for (i, x) in [Float(-0.32), 0.32].enumerated() {
            let joint: String = "wheel\(i)"
            k.joint(joint, .wheel, at: SIMD3(x, r, 0))
            k.add("tyre", "torus", SIMD3(x, r, 0), SIMD3(r * 2, motor ? 0.07 : 0.035, r * 2), rot: SIMD3(90, 0, 0), color: "#22222A", material: "rubber", joint: joint)
            if !motor {
                for spoke in 0..<3 {
                    k.add("spoke", "cylinder", SIMD3(x, r, 0), SIMD3(0.008, r * 1.9, 0.008), rot: SIMD3(0, 0, Float(spoke) * 60), color: "#B8C2CC",
                          material: "metal", joint: joint)
                }
            }
            k.add("hub", "cylinder", SIMD3(x, r, 0), SIMD3(0.05, 0.04, 0.05), rot: SIMD3(90, 0, 0), color: "#B8C2CC", material: "metal", joint: joint)
        }
        if motor {
            k.add("body", "roundedCube", SIMD3(0, r + 0.14, 0), SIMD3(0.5, 0.18, 0.18), color: color, material: "paint", param: 0.5)
            k.add("engine", "roundedCube", SIMD3(0, r, 0), SIMD3(0.2, 0.14, 0.16), color: "#5A5F6A", material: "metal", param: 0.3)
            k.add("seat", "roundedCube", SIMD3(-0.12, r + 0.25, 0), SIMD3(0.26, 0.05, 0.14), color: "#22222A", param: 0.5)
            k.add("handlebar", "cylinder", SIMD3(0.24, r + 0.33, 0), SIMD3(0.02, 0.02, 0.32), rot: SIMD3(90, 0, 0), color: "#B8C2CC", material: "chrome")
            k.add("headlight", "sphere", SIMD3(0.32, r + 0.24, 0), SIMD3(0.07, 0.07, 0.07), color: "#FFF2B0", material: "emissive")
        } else {
            k.limb("frame", from: SIMD3(-0.32, r, 0), to: SIMD3(-0.05, r + 0.26, 0), thickness: 0.025, color: color, joint: "body")
            k.limb("frame", from: SIMD3(-0.05, r + 0.26, 0), to: SIMD3(0.24, r + 0.28, 0), thickness: 0.025, color: color, joint: "body")
            k.limb("frame", from: SIMD3(0.24, r + 0.28, 0), to: SIMD3(0.32, r, 0), thickness: 0.025, color: color, joint: "body")
            k.limb("frame", from: SIMD3(-0.32, r, 0), to: SIMD3(0.0, r - 0.02, 0), thickness: 0.022, color: color, joint: "body")
            k.limb("frame", from: SIMD3(0.0, r - 0.02, 0), to: SIMD3(0.24, r + 0.28, 0), thickness: 0.022, color: color, joint: "body")
            k.add("seat", "roundedCube", SIMD3(-0.06, r + 0.3, 0), SIMD3(0.12, 0.03, 0.06), color: "#22222A", param: 0.5)
            k.add("handlebar", "cylinder", SIMD3(0.24, r + 0.34, 0), SIMD3(0.02, 0.02, 0.26), rot: SIMD3(90, 0, 0), color: "#22222A")
        }
        // A rider.
        let rider: VideoRig = humanoid("boy", color: accent == color ? "#3A6EA5" : accent, accent: color, seed: 4)
        for (i, part) in rider.parts.enumerated() {
            var p = part
            p.position = part.position * 0.62 + SIMD3(-0.04, r + 0.12, 0)
            p.size = part.size * 0.62
            k.parts.append(p)
            k.partJoints.append(rider.partJoints[i] == "head" ? "head" : "body")
        }
        k.joint("head", .head, at: SIMD3(-0.04, r + 0.55, 0), amplitude: 4)
        return k.rig(kind: kind)
    }

    public static func submarine(color: String, accent: String) -> VideoRig {
        var k = RigBuilder(main: color, accent: accent, unit: 1)
        k.add("hull", "capsule", SIMD3(0, 0.3, 0), SIMD3(0.28, 1.0, 0.28), rot: SIMD3(0, 0, 90), color: color, material: "paint")
        k.add("tower", "roundedCube", SIMD3(0.05, 0.5, 0), SIMD3(0.22, 0.16, 0.12), color: color, material: "paint", param: 0.4)
        k.add("periscope", "cylinder", SIMD3(0.1, 0.64, 0), SIMD3(0.02, 0.14, 0.02), color: "#5A5F6A")
        for i in 0..<3 {
            k.add("porthole", "cylinder", SIMD3(0.2 - Float(i) * 0.18, 0.32, 0.135), SIMD3(0.07, 0.02, 0.07), rot: SIMD3(90, 0, 0), color: "#9FD8F0", material: "glass")
        }
        k.joint("prop", .propeller, at: SIMD3(-0.55, 0.3, 0), axis: SIMD3(1, 0, 0))
        k.add("propeller", "cube", SIMD3(-0.55, 0.3, 0), SIMD3(0.02, 0.22, 0.05), color: accent, material: "metal", joint: "prop")
        k.add("propeller", "cube", SIMD3(-0.55, 0.3, 0), SIMD3(0.02, 0.05, 0.22), color: accent, material: "metal", joint: "prop")
        k.add("fin", "wedge", SIMD3(-0.45, 0.42, 0), SIMD3(0.14, 0.12, 0.02), color: accent)
        return k.rig(kind: "submarine")
    }

    public static func balloon(color: String) -> VideoRig {
        var k = RigBuilder(main: color, accent: color, unit: 1)
        k.add("balloon", "sphere", SIMD3(0, 0.78, 0), SIMD3(0.36, 0.42, 0.36), color: color, material: "plastic")
        k.add("shine", "sphere", SIMD3(0.08, 0.86, -0.1), SIMD3(0.07, 0.1, 0.05), color: "#FFFFFF", material: "emissive")
        k.add("knot", "cone", SIMD3(0, 0.55, 0), SIMD3(0.06, 0.05, 0.06), rot: SIMD3(180, 0, 0), color: color)
        k.add("string", "cylinder", SIMD3(0, 0.27, 0), SIMD3(0.006, 0.54, 0.006), color: "#EEEEEE")
        return k.rig(kind: "balloon")
    }

    public static func ball(color: String, accent: String) -> VideoRig {
        var k = RigBuilder(main: color, accent: accent, unit: 1)
        k.joint("roll", .wheel, at: SIMD3(0, 0.5, 0))
        k.add("ball", "sphere", SIMD3(0, 0.5, 0), SIMD3(1, 1, 1), color: color, joint: "roll")
        k.add("stripe", "torus", SIMD3(0, 0.5, 0), SIMD3(1.01, 0.12, 1.01), rot: SIMD3(90, 0, 0), color: accent == color ? "#FFFFFF" : accent, joint: "roll")
        k.add("stripe", "torus", SIMD3(0, 0.5, 0), SIMD3(1.01, 0.12, 1.01), color: accent == color ? "#FFFFFF" : accent, joint: "roll")
        return k.rig(kind: "ball")
    }

    public static func kite(color: String, accent: String) -> VideoRig {
        var k = RigBuilder(main: color, accent: accent, unit: 1)
        k.add("sail", "pyramid", SIMD3(0, 0.65, 0), SIMD3(0.6, 0.7, 0.04), rot: SIMD3(0, 0, 0), color: color)
        k.add("sail", "pyramid", SIMD3(0, 0.3, 0), SIMD3(0.6, 0.3, 0.04), rot: SIMD3(0, 0, 180), color: accent)
        k.add("spar", "cylinder", SIMD3(0, 0.5, 0.025), SIMD3(0.015, 1.0, 0.015), color: "#7A5236")
        for i in 0..<4 {
            k.add("bow", "cone", SIMD3(-0.05 - Float(i) * 0.08, 0.12 - Float(i) * 0.08, 0), SIMD3(0.06, 0.06, 0.02), rot: SIMD3(0, 0, 90), color: i % 2 == 0 ? accent : color)
        }
        return k.rig(kind: "kite")
    }

    public static func star(color: String) -> VideoRig {
        var k = RigBuilder(main: color, accent: color, unit: 1)
        k.joint("spin", .rotor, at: SIMD3(0, 0.5, 0), axis: SIMD3(0, 1, 0))
        for i in 0..<5 {
            let a: Float = Float(i) / 5 * 360
            let rad: Float = (a + 90) * Float.pi / 180
            k.add("point", "pyramid", SIMD3(cosf(rad) * 0.24, 0.5 + sinf(rad) * 0.24, 0), SIMD3(0.28, 0.42, 0.14), rot: SIMD3(0, 0, a), color: color,
                  material: "emissive", joint: "spin")
        }
        k.add("center", "sphere", SIMD3(0, 0.5, 0), SIMD3(0.36, 0.36, 0.2), color: color, material: "emissive", joint: "spin")
        return k.rig(kind: "star")
    }

    public static func planet(color: String, accent: String) -> VideoRig {
        var k = RigBuilder(main: color, accent: accent, unit: 1)
        k.joint("spin", .rotor, at: SIMD3(0, 0.5, 0), axis: SIMD3(0, 1, 0))
        k.add("planet", "sphere", SIMD3(0, 0.5, 0), SIMD3(1, 1, 1), color: color, joint: "spin")
        for i in 0..<3 {
            k.add("continent", "sphere", SIMD3(0.3 * cosf(Float(i) * 2.1), 0.5 + 0.2 * sinf(Float(i) * 1.7), 0.3 * sinf(Float(i) * 2.1)),
                  SIMD3(0.45, 0.3, 0.45), color: accent, joint: "spin")
        }
        k.add("ring", "torus", SIMD3(0, 0.5, 0), SIMD3(1.7, 0.03, 1.7), rot: SIMD3(18, 0, 8), color: "#E8D3A8")
        return k.rig(kind: "planet")
    }

    public static func blob(_ kind: String, color: String) -> VideoRig {
        var k = RigBuilder(main: color, accent: color, unit: 1)
        k.add("body", "sphere", SIMD3(0, 0.5, 0), SIMD3(1, 1, 1), color: color)
        k.eyes(head: SIMD3(0, 0.6, 0), r: 0.5, spread: 0.35, size: 0.22, joint: "body")
        return k.rig(kind: kind)
    }

    // MARK: Motion

    /// Rotation of every moving joint at one moment: axis and angle in radians. `scale` is
    /// the actor's size factor (wheels roll by distance over their real radius).
    public static func jointAngles(_ rig: VideoRig, pose: ActorPose, action: String, time: Double, scale: Double = 1) -> [String: (axis: SIMD3<Float>, angle: Float)] {
        var out: [String: (axis: SIMD3<Float>, angle: Float)] = [:]
        let moving: Bool = pose.speed > 0.05
        let stride: Float = moving ? Float(Swift.min(pose.speed / 1.2 + 0.4, 1)) : 0
        let cycle: Float = Float(pose.phase) * 2 * Float.pi
        let t: Float = Float(time)
        let wheelPivot: Float = rig.joints.first(where: { $0.role == .wheel })?.pivot.y ?? 0.3
        let wheelRadius: Float = Swift.max(wheelPivot * Float(Swift.max(scale, 0.01)), 0.02)
        let deg: Float = Float.pi / 180
        for j in rig.joints {
            var angle: Float = 0
            var axis: SIMD3<Float> = j.axis
            let swing: Float = sinf(cycle + j.phase * 2 * Float.pi)
            switch j.role {
            case .leg:
                angle = swing * j.amplitude * stride
                switch action {
                case "jump":
                    // Legs tuck up in the air.
                    angle = -j.amplitude * 0.6 * Float(Swift.max(0, sin(pose.phase * Double.pi)))
                case "sleep":
                    angle = 0
                case "dance":
                    angle = sinf(t * 5 + j.phase * 2 * Float.pi) * j.amplitude * 0.45
                default:
                    break
                }
            case .arm:
                angle = swing * j.amplitude * Swift.max(stride, 0.15)
                let right: Bool = j.name.hasSuffix("R")
                switch action {
                case "wave":
                    if right { angle = 150 + sinf(t * 9) * 20 }
                case "dance":
                    // Alternate pumps, readable from the side.
                    let pump: Float = sinf(t * 5)
                    angle = right ? 90 + 70 * pump : 90 - 70 * pump
                case "fight":
                    if right { angle = 60 + sinf(t * 10) * 50 } else { angle = 35 }
                case "sleep":
                    angle = 0
                default:
                    if pose.flap != 0 && !moving && (rig.kind == "ghost" || rig.kind == "monster") {
                        angle = Float(pose.flap) * j.amplitude
                    }
                }
            case .wing:
                angle = Float(pose.flap) * j.amplitude * (j.name.hasSuffix("L") ? -1 : 1)
                if rig.kind == "butterfly" {
                    // Rest in a V, beat from there.
                    let beat: Float = 35 + Float(pose.flap) * 35
                    angle = j.name.hasSuffix("L") ? beat : -beat
                }
                if action == "sleep" || (!moving && action != "fly" && action != "float" && rig.kind != "butterfly") {
                    // Folded and still on the ground, a gentle breath.
                    angle = sinf(t * 1.5) * 4 * (j.name.hasSuffix("L") ? -1 : 1)
                }
            case .tail:
                let wag: Float = action == "play" || action == "chase" || action == "dance" ? 12 : 4
                angle = sinf(t * wag + j.phase * 6) * j.amplitude
            case .fin:
                angle = swing * j.amplitude * Swift.max(stride, 0.3)
            case .head:
                angle = sinf(cycle * 2) * j.amplitude * 0.3 * stride
                switch action {
                case "sleep": angle = -15
                case "eat": angle = -20 + sinf(t * 8) * 10
                case "dance": angle = sinf(t * 5) * 10
                case "wave", "explore":
                    // A look around.
                    axis = SIMD3(0, 1, 0)
                    angle = sinf(t * 1.3) * 25
                default: break
                }
            case .jaw:
                angle = action == "fight" || action == "roar" || action == "chase" ? -abs(sinf(t * 5)) * j.amplitude : 0
            case .wheel:
                angle = -Float(pose.travelled) / wheelRadius / deg
            case .rotor:
                angle = t * (rig.kind == "planet" || rig.kind == "star" ? 30 : 1500)
            case .propeller:
                angle = t * 1200
            case .ear, .body, .none:
                angle = 0
            }
            if angle != 0 { out[j.name] = (axis, angle * deg) }
        }
        return out
    }

    /// World transform of every part at one moment (same order as `rig.parts`): the actor's
    /// place, heading, lean, squash and growth, then the joint swings, then the part itself.
    /// Each matrix maps the part's mesh built at its own size (centred on the origin).
    public static func partTransforms(_ rig: VideoRig, track: ActorTrack, pose: ActorPose, time: Double) -> [RigMatrix] {
        let action: String = track.action(at: time)
        let actor: RigMatrix = actorMatrix(track: track, pose: pose)
        let angles = jointAngles(rig, pose: pose, action: action, time: time, scale: track.scale * pose.growth)
        var jointMatrix: [String: RigMatrix] = [:]
        for j in rig.joints {
            guard let a = angles[j.name] else { continue }
            let swing: RigMatrix = RigMatrix.translation(j.pivot).times(RigMatrix.rotation(axis: a.axis, angle: a.angle)).times(RigMatrix.translation(-j.pivot))
            jointMatrix[j.name] = swing
        }
        var out: [RigMatrix] = []
        out.reserveCapacity(rig.parts.count)
        for (i, part) in rig.parts.enumerated() {
            let local: RigMatrix = RigMatrix.translation(part.position).times(RigMatrix.euler(degrees: part.rotation))
            var m: RigMatrix = local
            if let swing = jointMatrix[rig.partJoints[i]] { m = swing.times(local) }
            out.append(actor.times(m))
        }
        return out
    }

    /// Model to world for an actor: lifted by its bob, turned to its heading (models face
    /// +x, heading 0 faces +z), leaning forward, squashed or stretched, grown, scaled.
    public static func actorMatrix(track: ActorTrack, pose: ActorPose) -> RigMatrix {
        let p = SIMD3<Float>(Float(pose.position.x), Float(pose.position.y + pose.bob), Float(pose.position.z))
        let yaw: Float = Float(pose.heading - Double.pi / 2 + pose.spin)
        let s: Float = Float(Swift.max(track.scale * pose.growth, 0.001))
        let squash: Float = Float(Swift.min(Swift.max(pose.squash, 0.5), 1.6))
        let wide: Float = 1 / squash.squareRoot()
        let lean: Float = Float(-pose.lean)
        return RigMatrix.translation(p)
            .times(RigMatrix.rotation(axis: SIMD3(0, 1, 0), angle: yaw))
            .times(RigMatrix.rotation(axis: SIMD3(0, 0, 1), angle: lean))
            .times(RigMatrix.scale(SIMD3(s * wide, s * squash, s * wide)))
    }
}

/// A 4×4 affine transform stored by columns (the layout of simd_float4x4), with named
/// methods instead of operators so expressions stay quick to type-check.
public struct RigMatrix: Equatable {
    public var c0: SIMD4<Float>
    public var c1: SIMD4<Float>
    public var c2: SIMD4<Float>
    public var c3: SIMD4<Float>

    public static let identity = RigMatrix(c0: SIMD4(1, 0, 0, 0), c1: SIMD4(0, 1, 0, 0), c2: SIMD4(0, 0, 1, 0), c3: SIMD4(0, 0, 0, 1))

    public static func translation(_ t: SIMD3<Float>) -> RigMatrix {
        RigMatrix(c0: SIMD4(1, 0, 0, 0), c1: SIMD4(0, 1, 0, 0), c2: SIMD4(0, 0, 1, 0), c3: SIMD4(t.x, t.y, t.z, 1))
    }

    public static func scale(_ s: SIMD3<Float>) -> RigMatrix {
        RigMatrix(c0: SIMD4(s.x, 0, 0, 0), c1: SIMD4(0, s.y, 0, 0), c2: SIMD4(0, 0, s.z, 0), c3: SIMD4(0, 0, 0, 1))
    }

    /// Rotation about a unit axis (right-handed, radians).
    public static func rotation(axis: SIMD3<Float>, angle: Float) -> RigMatrix {
        let len: Float = (axis.x * axis.x + axis.y * axis.y + axis.z * axis.z).squareRoot()
        guard len > 1e-6 else { return identity }
        let x: Float = axis.x / len
        let y: Float = axis.y / len
        let z: Float = axis.z / len
        let c: Float = cosf(angle)
        let s: Float = sinf(angle)
        let k: Float = 1 - c
        let col0 = SIMD4<Float>(c + x * x * k, y * x * k + z * s, z * x * k - y * s, 0)
        let col1 = SIMD4<Float>(x * y * k - z * s, c + y * y * k, z * y * k + x * s, 0)
        let col2 = SIMD4<Float>(x * z * k + y * s, y * z * k - x * s, c + z * z * k, 0)
        return RigMatrix(c0: col0, c1: col1, c2: col2, c3: SIMD4(0, 0, 0, 1))
    }

    /// Euler angles in degrees applied z, then x, then y (the part convention).
    public static func euler(degrees d: SIMD3<Float>) -> RigMatrix {
        if d.x == 0 && d.y == 0 && d.z == 0 { return identity }
        let r: Float = Float.pi / 180
        let rz: RigMatrix = rotation(axis: SIMD3(0, 0, 1), angle: d.z * r)
        let rx: RigMatrix = rotation(axis: SIMD3(1, 0, 0), angle: d.x * r)
        let ry: RigMatrix = rotation(axis: SIMD3(0, 1, 0), angle: d.y * r)
        return ry.times(rx).times(rz)
    }

    public func times(_ m: RigMatrix) -> RigMatrix {
        RigMatrix(c0: apply4(m.c0), c1: apply4(m.c1), c2: apply4(m.c2), c3: apply4(m.c3))
    }

    public func apply4(_ v: SIMD4<Float>) -> SIMD4<Float> {
        let a: SIMD4<Float> = c0 * v.x
        let b: SIMD4<Float> = c1 * v.y
        let c: SIMD4<Float> = c2 * v.z
        let d: SIMD4<Float> = c3 * v.w
        return a + b + c + d
    }

    /// A point (w = 1).
    public func point(_ p: SIMD3<Float>) -> SIMD3<Float> {
        let v: SIMD4<Float> = apply4(SIMD4(p.x, p.y, p.z, 1))
        return SIMD3(v.x, v.y, v.z)
    }

    /// A direction (w = 0, no translation).
    public func direction(_ d: SIMD3<Float>) -> SIMD3<Float> {
        let v: SIMD4<Float> = apply4(SIMD4(d.x, d.y, d.z, 0))
        return SIMD3(v.x, v.y, v.z)
    }

    /// Transforms a surface normal correctly under non-uniform scale (cofactor matrix).
    public func normal(_ n: SIMD3<Float>) -> SIMD3<Float> {
        let a = SIMD3<Float>(c0.x, c0.y, c0.z)
        let b = SIMD3<Float>(c1.x, c1.y, c1.z)
        let c = SIMD3<Float>(c2.x, c2.y, c2.z)
        let bc: SIMD3<Float> = RigMatrix.cross(b, c)
        let ca: SIMD3<Float> = RigMatrix.cross(c, a)
        let ab: SIMD3<Float> = RigMatrix.cross(a, b)
        let v: SIMD3<Float> = bc * n.x + ca * n.y + ab * n.z
        let len: Float = (v.x * v.x + v.y * v.y + v.z * v.z).squareRoot()
        return len > 1e-12 ? v / len : SIMD3(0, 1, 0)
    }

    public static func cross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
    }

    public var translation: SIMD3<Float> { SIMD3(c3.x, c3.y, c3.z) }

    public init(c0: SIMD4<Float>, c1: SIMD4<Float>, c2: SIMD4<Float>, c3: SIMD4<Float>) {
        self.c0 = c0
        self.c1 = c1
        self.c2 = c2
        self.c3 = c3
    }
}
