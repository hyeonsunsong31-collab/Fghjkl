import Foundation

/// One shape of a cartoon character in its own space: height 1 (feet at y = 0), facing +x, y up.
public struct FlatPart {
    public enum Kind {
        /// Filled with a dark outline around the silhouette of its layer.
        case body
        /// Filled, no outline (drawn with the bodies).
        case plain
        /// Filled on top of its layer's bodies (eyes, spots, shine).
        case detail
        /// An open line of the given width (local units), drawn with the details.
        case line(Double)
    }
    public var points: [FP]
    public var color: VColor
    public var layer: Int
    public var kind: Kind

    public init(points: [FP], color: VColor, layer: Int, kind: Kind) {
        self.points = points
        self.color = color
        self.layer = layer
        self.kind = kind
    }
}

/// Builds characters out of simple shapes.
public struct FlatRig {
    public var parts: [FlatPart] = []

    public mutating func add(_ pts: [FP], _ c: VColor, _ layer: Int, _ kind: FlatPart.Kind = .body) {
        parts.append(FlatPart(points: pts, color: c, layer: layer, kind: kind))
    }

    public mutating func ellipse(_ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double, _ c: VColor, _ layer: Int,
                          rot: Double = 0, _ kind: FlatPart.Kind = .body) {
        add(FlatShapes.ellipse(cx, cy, rx, ry, rotation: rot, segments: 28), c, layer, kind)
    }

    public mutating func capsule(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, _ r: Double, _ c: VColor, _ layer: Int,
                          _ kind: FlatPart.Kind = .body) {
        add(capsulePoints(FP(x0, y0), FP(x1, y1), r), c, layer, kind)
    }

    /// A limb hanging from (hx, hy) swung by `angle` (radians, positive = forward); returns its end.
    @discardableResult
    public mutating func limb(_ hx: Double, _ hy: Double, _ length: Double, _ r: Double, _ angle: Double, _ c: VColor, _ layer: Int) -> FP {
        let ex: Double = hx + sin(angle) * length
        let ey: Double = hy - cos(angle) * length
        capsule(hx, hy, ex, ey, r, c, layer)
        return FP(ex, ey)
    }

    public mutating func poly(_ xy: [(Double, Double)], _ c: VColor, _ layer: Int, _ kind: FlatPart.Kind = .body) {
        add(xy.map { FP($0.0, $0.1) }, c, layer, kind)
    }

    public mutating func line(_ xy: [(Double, Double)], _ w: Double, _ c: VColor, _ layer: Int) {
        add(xy.map { FP($0.0, $0.1) }, c, layer, .line(w))
    }

    public mutating func roundRect(_ cx: Double, _ cy: Double, _ w: Double, _ h: Double, _ r: Double, _ c: VColor, _ layer: Int,
                            _ kind: FlatPart.Kind = .body) {
        add(FlatShapes.roundedRect(cx - w / 2, cy - h / 2, w, h, r), c, layer, kind)
    }

    /// A cartoon eye: dark oval with a shine; a curved line when blinking.
    public mutating func eye(_ cx: Double, _ cy: Double, _ r: Double, blink: Bool, _ layer: Int, dark: VColor = VColor(hex: "#1E1A26")) {
        if blink {
            line([(cx - r, cy), (cx, cy - r * 0.35), (cx + r, cy)], r * 0.45, dark, layer)
            return
        }
        ellipse(cx, cy, r * 0.8, r, dark, layer, .detail)
        ellipse(cx + r * 0.25, cy + r * 0.35, r * 0.32, r * 0.32, VColor.white, layer, .detail)
    }

    public mutating func smile(_ cx: Double, _ cy: Double, _ w: Double, _ layer: Int, open: Bool = false) {
        let dark = VColor(hex: "#3A2230")
        if open {
            ellipse(cx, cy - w * 0.2, w * 0.45, w * 0.35, dark, layer, .detail)
            ellipse(cx, cy - w * 0.35, w * 0.25, w * 0.15, VColor(hex: "#E8606E"), layer, .detail)
        } else {
            line([(cx - w / 2, cy + w * 0.1), (cx, cy - w * 0.22), (cx + w / 2, cy + w * 0.1)], w * 0.22, dark, layer)
        }
    }

    public func capsulePoints(_ a: FP, _ b: FP, _ r: Double) -> [FP] {
        let dx: Double = b.x - a.x
        let dy: Double = b.y - a.y
        let angle: Double = atan2(dy, dx)
        var out: [FP] = []
        let steps = 7
        for k in 0...steps {
            let t: Double = angle - Double.pi / 2 + Double(k) / Double(steps) * Double.pi
            out.append(FP(b.x + cos(t) * r, b.y + sin(t) * r))
        }
        for k in 0...steps {
            let t: Double = angle + Double.pi / 2 + Double(k) / Double(steps) * Double.pi
            out.append(FP(a.x + cos(t) * r, a.y + sin(t) * r))
        }
        return out
    }

    public init(parts: [FlatPart] = []) {
        self.parts = parts
    }
}

/// The original cartoon cast of the flat 2D style, drawn from simple shapes and posed every frame.
public enum FlatCharacters {
    public struct Look {
        public var color: VColor
        public var accent: VColor
        public var phase: Double
        public var flap: Double
        public var moving: Bool
        public var action: String
        public var time: Double
        public var id: Int
        /// Wheel spin and rolling (radians).
        public var roll: Double
        public var blink: Bool

        public init(color: VColor, accent: VColor, phase: Double, flap: Double, moving: Bool, action: String, time: Double, id: Int, roll: Double, blink: Bool) {
            self.color = color
            self.accent = accent
            self.phase = phase
            self.flap = flap
            self.moving = moving
            self.action = action
            self.time = time
            self.id = id
            self.roll = roll
            self.blink = blink
        }
    }

    public static let ink = VColor(hex: "#2A2333")
    public static let skin = VColor(hex: "#F6CDA8")
    public static let hairColors: [String] = ["#5B3A29", "#2B211E", "#E0B04A", "#B5512E", "#3B2F4F", "#8A5A3B"]

    /// Shapes of a character for one pose (layers 0 back … 3 front).
    public static func parts(kind: String, look: Look) -> [FlatPart] {
        var rig = FlatRig()
        switch kind {
        case "cat", "dog", "fox", "bear", "horse", "unicorn", "rabbit": quadruped(&rig, kind: kind, look: look)
        case "dragon": quadruped(&rig, kind: kind, look: look)
        case "dinosaur": dinosaur(&rig, look: look)
        case "girl", "boy", "people", "knight", "wizard", "princess", "ninja", "astronaut": human(&rig, kind: kind, look: look)
        case "bird": bird(&rig, look: look)
        case "penguin": penguin(&rig, look: look)
        case "fish", "whale", "dolphin", "shark": fish(&rig, kind: kind, look: look)
        case "slime": slime(&rig, look: look)
        case "ghost": ghost(&rig, look: look)
        case "monster": monster(&rig, look: look)
        case "robot": robot(&rig, look: look)
        case "frog": frog(&rig, look: look)
        case "turtle": turtle(&rig, look: look)
        case "butterfly": butterfly(&rig, look: look)
        case "car", "truck", "bus": car(&rig, kind: kind, look: look)
        case "train": train(&rig, look: look)
        case "bicycle", "motorcycle": bike(&rig, kind: kind, look: look)
        case "airplane": airplane(&rig, look: look)
        case "helicopter": helicopter(&rig, look: look)
        case "rocket": rocket(&rig, look: look)
        case "spaceship": spaceship(&rig, look: look)
        case "boat": boat(&rig, look: look)
        case "submarine": submarine(&rig, look: look)
        case "balloon": balloon(&rig, look: look)
        case "kite": kite(&rig, look: look)
        case "ball": ball(&rig, look: look)
        case "star": star(&rig, look: look)
        case "planet": planet(&rig, look: look)
        case "flower": flower(&rig, look: look)
        case "tree": tree(&rig, look: look)
        case "house": house(&rig, look: look)
        case "castle": castle(&rig, look: look)
        default: slime(&rig, look: look)
        }
        return rig.parts
    }

    // MARK: Animals on four legs

    private static func quadruped(_ r: inout FlatRig, kind: String, look: Look) {
        let c: VColor = look.color
        let shade: VColor = c.scaled(0.8)
        let light: VColor = c.mixed(.white, 0.55)
        var aspect: Double = 1.5
        var legLen: Double = 0.36
        var legW: Double = 0.075
        var bodyY: Double = 0.5
        var bodyRY: Double = 0.2
        var headR: Double = 0.27
        var headX: Double = 0.58
        var headY: Double = 0.76
        switch kind {
        case "dog": aspect = 1.35; headR = 0.27; headX = 0.55; headY = 0.78
        case "fox": aspect = 1.5; legW = 0.065
        case "bear": aspect = 1.35; legLen = 0.3; legW = 0.11; bodyY = 0.5; bodyRY = 0.26; headR = 0.27; headX = 0.6; headY = 0.74
        case "horse", "unicorn": aspect = 1.25; legLen = 0.5; legW = 0.06; bodyY = 0.62; bodyRY = 0.17; headR = 0.16; headX = 0.62; headY = 0.92
        case "rabbit": aspect = 1.1; legLen = 0.18; legW = 0.07; bodyY = 0.36; bodyRY = 0.22; headR = 0.25; headX = 0.38; headY = 0.66
        case "dragon": aspect = 1.6; legLen = 0.3; legW = 0.09; bodyY = 0.46; bodyRY = 0.22; headR = 0.22; headX = 0.72; headY = 0.82
        default: break
        }
        let bodyRX: Double = aspect * 0.36
        let swing: Double = look.moving ? 0.55 : 0
        let p: Double = look.phase * 2 * Double.pi
        let hipY: Double = bodyY - bodyRY * 0.3
        let frontX: Double = bodyRX * 0.62
        let backX: Double = -bodyRX * 0.62
        let len: Double = hipY
        _ = legLen
        // Far legs, tail behind, wings behind.
        r.limb(frontX - 0.05, hipY, len, legW, sin(p + Double.pi) * swing, shade, 0)
        r.limb(backX - 0.05, hipY, len, legW, sin(p) * swing, shade, 0)
        if kind == "dragon" {
            let flap: Double = look.flap
            let wingTipY: Double = bodyY + 0.55 + flap * 0.25
            r.poly([(0.05, bodyY + 0.12), (-0.25, wingTipY), (-0.55, bodyY + 0.3 + flap * 0.15), (-0.35, bodyY + 0.18)], look.accent.scaled(0.8), 0)
        }
        // Tail.
        let tailBase = FP(-bodyRX * 0.92, bodyY + 0.04)
        let wag: Double = sin(look.time * (kind == "dog" ? 14 : 3) + Double(look.id)) * (kind == "dog" ? 0.12 : 0.06)
        switch kind {
        case "cat":
            let pts: [FP] = [tailBase, FP(tailBase.x - 0.18, tailBase.y + 0.1), FP(tailBase.x - 0.24, tailBase.y + 0.3 + wag), FP(tailBase.x - 0.16, tailBase.y + 0.45 + wag)]
            r.add(FlatShapes.ribbon(pts, 0.09, 0.06), c, 1)
        case "dog":
            let pts: [FP] = [tailBase, FP(tailBase.x - 0.1 + wag, tailBase.y + 0.16), FP(tailBase.x - 0.06 + wag * 1.5, tailBase.y + 0.28)]
            r.add(FlatShapes.ribbon(pts, 0.08, 0.05), c, 1)
        case "fox":
            let pts: [FP] = [tailBase, FP(tailBase.x - 0.22, tailBase.y + 0.02), FP(tailBase.x - 0.42, tailBase.y + 0.12 + wag), FP(tailBase.x - 0.5, tailBase.y + 0.26 + wag)]
            r.add(FlatShapes.ribbon(pts, 0.12, 0.2), c, 1)
            r.ellipse(tailBase.x - 0.5, tailBase.y + 0.28 + wag, 0.08, 0.07, .white, 1, .detail)
        case "bear", "rabbit":
            r.ellipse(tailBase.x + 0.02, tailBase.y + 0.05, 0.07, 0.07, kind == "rabbit" ? .white : c, 1)
        case "horse", "unicorn":
            let pts: [FP] = [FP(tailBase.x + 0.02, tailBase.y + 0.08), FP(tailBase.x - 0.12, tailBase.y - 0.05 + wag), FP(tailBase.x - 0.16, tailBase.y - 0.3 + wag)]
            r.add(FlatShapes.ribbon(pts, 0.1, 0.16), look.accent, 1)
        case "dragon":
            let pts: [FP] = [tailBase, FP(tailBase.x - 0.3, tailBase.y - 0.12), FP(tailBase.x - 0.55, tailBase.y - 0.05 + wag), FP(tailBase.x - 0.72, tailBase.y + 0.12 + wag)]
            r.add(FlatShapes.ribbon(pts, 0.14, 0.04), c, 1)
            r.poly([(tailBase.x - 0.72, tailBase.y + 0.2 + wag), (tailBase.x - 0.84, tailBase.y + 0.08 + wag), (tailBase.x - 0.7, tailBase.y + 0.02 + wag)], look.accent, 1)
        default:
            break
        }
        // Body and neck.
        r.ellipse(0, bodyY, bodyRX, bodyRY, c, 1)
        if kind == "horse" || kind == "unicorn" || kind == "dragon" {
            r.add(FlatShapes.ribbon([FP(frontX * 0.9, bodyY + 0.02), FP(headX - 0.06, headY - 0.06)], 0.2, 0.15), c, 1)
        }
        // Belly.
        if kind == "fox" || kind == "cat" || kind == "dragon" {
            r.ellipse(frontX * 0.5, bodyY - bodyRY * 0.35, bodyRX * 0.45, bodyRY * 0.5, kind == "dragon" ? look.accent.mixed(.white, 0.3) : light, 1, .detail)
        }
        // Spikes along the back.
        if kind == "dragon" {
            for k in 0..<4 {
                let x: Double = -bodyRX * 0.6 + Double(k) * bodyRX * 0.38
                let y: Double = bodyY + bodyRY * 0.92
                r.poly([(x - 0.06, y - 0.02), (x, y + 0.11), (x + 0.06, y - 0.02)], look.accent, 1)
            }
        }
        // Head.
        let bob: Double = look.moving ? sin(p * 2) * 0.01 : 0
        let hy: Double = headY + bob
        // Ears behind the head.
        switch kind {
        case "cat", "fox":
            let big: Double = kind == "fox" ? 1.25 : 1
            for (dx, col) in [(-0.1, shade), (0.08, c)] {
                let ex: Double = headX + dx
                r.poly([(ex - 0.08 * big, hy + headR * 0.55), (ex - 0.02 * big, hy + headR + 0.14 * big), (ex + 0.07 * big, hy + headR * 0.6)], col, 1)
            }
        case "bear":
            r.ellipse(headX - 0.13, hy + headR * 0.82, 0.08, 0.08, shade, 1)
            r.ellipse(headX + 0.1, hy + headR * 0.85, 0.08, 0.08, c, 1)
        case "rabbit":
            r.ellipse(headX - 0.1, hy + headR + 0.2, 0.06, 0.2, shade, 1, rot: 0.15)
            r.ellipse(headX + 0.05, hy + headR + 0.22, 0.065, 0.21, c, 1, rot: -0.1)
            r.ellipse(headX + 0.05, hy + headR + 0.22, 0.03, 0.15, VColor(hex: "#F4A7B9"), 1, rot: -0.1, .detail)
        case "horse", "unicorn":
            r.poly([(headX - 0.08, hy + headR * 0.6), (headX - 0.04, hy + headR + 0.12), (headX + 0.02, hy + headR * 0.7)], c, 1)
        case "dragon":
            r.poly([(headX - 0.12, hy + headR * 0.5), (headX - 0.26, hy + headR + 0.18), (headX - 0.04, hy + headR * 0.8)], look.accent, 1)
            r.poly([(headX - 0.02, hy + headR * 0.6), (headX - 0.1, hy + headR + 0.2), (headX + 0.06, hy + headR * 0.85)], look.accent, 1)
        default:
            break
        }
        if kind == "horse" || kind == "unicorn" || kind == "dragon" {
            // Long face.
            r.ellipse(headX, hy, headR * 1.05, headR * 0.95, c, 1)
            r.ellipse(headX + headR * 1.0, hy - headR * 0.25, headR * 0.75, headR * 0.6, c, 1)
            r.ellipse(headX + headR * 1.45, hy - headR * 0.2, headR * 0.12, headR * 0.1, ink, 1, .detail)
        } else {
            r.ellipse(headX, hy, headR, headR * 0.92, c, 1)
        }
        if kind == "dog" {
            r.ellipse(headX - headR * 0.75, hy + headR * 0.1, headR * 0.32, headR * 0.6, look.accent.scaled(0.85), 1, rot: -0.25)
        }
        if kind == "horse" || kind == "unicorn" {
            r.add(FlatShapes.ribbon([FP(headX - headR * 0.8, hy + headR * 0.7), FP(headX - headR * 1.6, hy - headR * 0.4), FP(frontX * 0.9, bodyY + 0.1)], 0.12, 0.08), look.accent, 1)
        }
        if kind == "unicorn" {
            r.poly([(headX + 0.02, hy + headR * 0.8), (headX + 0.12, hy + headR + 0.3), (headX + 0.1, hy + headR * 0.75)], VColor(hex: "#F2C14E"), 1)
        }
        // Face.
        let snoutX: Double = headX + headR * 0.62
        if kind == "cat" || kind == "fox" || kind == "dog" || kind == "bear" {
            let snoutCol: VColor = kind == "bear" ? c.mixed(.white, 0.45) : light
            r.ellipse(snoutX, hy - headR * 0.3, headR * (kind == "fox" ? 0.5 : 0.42), headR * 0.3, snoutCol, 1, .detail)
            r.ellipse(snoutX + headR * 0.3, hy - headR * 0.18, headR * 0.12, headR * 0.09, ink, 1, .detail)
        }
        if kind == "rabbit" {
            r.ellipse(headX + headR * 0.85, hy - headR * 0.15, headR * 0.1, headR * 0.08, VColor(hex: "#F07C99"), 1, .detail)
        }
        let eyeX: Double = headX + headR * (kind == "horse" || kind == "unicorn" || kind == "dragon" ? 0.25 : 0.35)
        r.eye(eyeX, hy + headR * 0.15, headR * 0.17, blink: look.blink, 1)
        r.eye(eyeX - headR * 0.42, hy + headR * 0.17, headR * 0.15, blink: look.blink, 1)
        if kind == "cat" {
            let w = VColor(hex: "#2A2333").withAlpha(0.7)
            r.line([(snoutX + headR * 0.2, hy - headR * 0.3), (snoutX + headR * 0.75, hy - headR * 0.25)], 0.012, w, 1)
            r.line([(snoutX + headR * 0.2, hy - headR * 0.38), (snoutX + headR * 0.72, hy - headR * 0.45)], 0.012, w, 1)
        }
        if kind != "horse" && kind != "unicorn" && kind != "dragon" {
            r.ellipse(headX + headR * 0.55, hy - headR * 0.05, headR * 0.12, headR * 0.08, VColor(hex: "#FF8FA3").withAlpha(0.6), 1, .detail)
        }
        // Near legs.
        r.limb(frontX + 0.02, hipY, len, legW, sin(p) * swing, c, 2)
        r.limb(backX + 0.02, hipY, len, legW, sin(p + Double.pi) * swing, c, 2)
        if kind == "dragon" {
            let flap: Double = look.flap
            r.poly([(0.0, bodyY + 0.14), (-0.1, bodyY + 0.62 + flap * 0.3), (-0.42, bodyY + 0.42 + flap * 0.2), (-0.62, bodyY + 0.22 + flap * 0.1), (-0.3, bodyY + 0.12)], look.accent, 2)
        }
    }

    private static func dinosaur(_ r: inout FlatRig, look: Look) {
        let c: VColor = look.color
        let shade: VColor = c.scaled(0.8)
        let p: Double = look.phase * 2 * Double.pi
        let swing: Double = look.moving ? 0.5 : 0
        r.limb(-0.05, 0.42, 0.42, 0.1, sin(p + Double.pi) * swing, shade, 0)
        r.add(FlatShapes.ribbon([FP(-0.2, 0.5), FP(-0.6, 0.42), FP(-0.95, 0.3 + sin(look.time * 2) * 0.03)], 0.3, 0.04), c, 1)
        r.ellipse(0.02, 0.55, 0.34, 0.24, c, 1, rot: 0.25)
        r.ellipse(0.1, 0.48, 0.2, 0.13, c.mixed(.white, 0.4), 1, rot: 0.25, .detail)
        r.add(FlatShapes.ribbon([FP(0.18, 0.62), FP(0.32, 0.8)], 0.22, 0.18), c, 1)
        r.roundRect(0.45, 0.86, 0.42, 0.24, 0.1, c, 1)
        r.eye(0.5, 0.92, 0.035, blink: look.blink, 1)
        r.line([(0.36, 0.79), (0.64, 0.8)], 0.012, ink, 1)
        for k in 0..<3 { r.poly([(0.44 + Double(k) * 0.06, 0.79), (0.47 + Double(k) * 0.06, 0.75), (0.5 + Double(k) * 0.06, 0.79)], .white, 1, .detail) }
        for k in 0..<4 {
            let x: Double = -0.3 + Double(k) * 0.14
            r.poly([(x - 0.04, 0.72 - Double(k) * 0.01), (x, 0.82 - Double(k) * 0.01), (x + 0.04, 0.72 - Double(k) * 0.01)], look.accent, 1)
        }
        r.limb(0.22, 0.56, 0.12, 0.03, -0.6 + sin(look.time * 3) * 0.2, c, 2)
        r.limb(0.05, 0.42, 0.42, 0.1, sin(p) * swing, c, 2)
    }

    // MARK: People

    private static func human(_ r: inout FlatRig, kind: String, look: Look) {
        let p: Double = look.phase * 2 * Double.pi
        let moving: Bool = look.moving
        let swing: Double = moving ? 0.55 : 0
        var outfit: VColor = look.color
        var trousers: VColor = look.accent.scaled(0.7)
        let hair: VColor = VColor(hex: hairColors[look.id % hairColors.count])
        var showHair: Bool = true
        var faceSkin: VColor = skin
        let girlish: Bool = kind == "girl" || kind == "princess" || (kind == "people" && look.id % 2 == 1)
        if kind == "knight" { trousers = outfit.scaled(0.75) }
        if kind == "ninja" { outfit = look.color.luminance > 0.5 ? VColor(hex: "#2E2B3A") : look.color; trousers = outfit }
        if kind == "astronaut" { outfit = VColor(hex: "#F2F4F8"); trousers = outfit; showHair = false }
        if kind == "knight" { showHair = false; faceSkin = skin }
        var armAngle: Double = sin(p) * swing
        var waveArm: Double? = nil
        if look.action == "wave" { waveArm = Double.pi - 0.5 + sin(look.time * 9) * 0.4 }
        if look.action == "dance" { armAngle = sin(look.time * 6) * 1.2; waveArm = Double.pi * 0.8 + sin(look.time * 6) * 0.5 }
        if look.action == "fight" { waveArm = Double.pi * 0.5 + look.flap * 0.6 }
        let legShade: VColor = trousers.scaled(0.8)
        // Far side.
        let farHand: FP = r.limb(-0.01, 0.53, 0.25, 0.055, -armAngle, kind == "astronaut" ? outfit.scaled(0.85) : outfit.scaled(0.8), 0)
        r.ellipse(farHand.x, farHand.y, 0.05, 0.05, kind == "knight" || kind == "astronaut" ? outfit.scaled(0.8) : skin.scaled(0.9), 0)
        if kind == "knight" {
            r.roundRect(farHand.x - 0.05, farHand.y + 0.05, 0.22, 0.3, 0.06, look.accent, 0)
            r.ellipse(farHand.x - 0.05, farHand.y + 0.05, 0.05, 0.05, VColor(hex: "#F2C14E"), 0, .detail)
        }
        let farFoot: FP = r.limb(-0.02, 0.27, 0.25, 0.065, -sin(p) * swing, legShade, 0)
        r.ellipse(farFoot.x + 0.03, farFoot.y + 0.02, 0.07, 0.04, VColor(hex: "#3A2E3A"), 0)
        if kind == "astronaut" { r.roundRect(-0.17, 0.46, 0.14, 0.28, 0.05, VColor(hex: "#C9CED8"), 0) }
        if girlish && showHair { r.roundRect(-0.06, 0.66, 0.36, 0.36, 0.12, hair, 1) }
        // Body.
        if kind == "wizard" || kind == "princess" {
            r.poly([(-0.15, 0.58), (0.15, 0.58), (0.24, 0.04), (-0.24, 0.04)], outfit, 1)
            r.line([(-0.22, 0.08), (0.22, 0.08)], 0.03, look.accent, 1)
        } else if girlish {
            r.poly([(-0.14, 0.58), (0.14, 0.58), (0.21, 0.26), (-0.21, 0.26)], outfit, 1)
        } else {
            r.roundRect(0, 0.42, 0.3, 0.32, 0.08, outfit, 1)
            r.roundRect(0, 0.28, 0.3, 0.07, 0.03, trousers, 1)
        }
        if kind == "knight" {
            r.roundRect(0, 0.44, 0.22, 0.2, 0.06, outfit.mixed(.white, 0.3), 1, .detail)
            r.line([(0, 0.52), (0, 0.38)], 0.02, look.accent, 1)
        }
        if kind == "ninja" { r.line([(-0.15, 0.36), (0.15, 0.36)], 0.035, look.accent, 1) }
        // Head.
        let headY: Double = 0.79 + (moving ? abs(sin(p)) * 0.012 : 0)
        let hx: Double = 0.03
        if kind == "astronaut" {
            r.ellipse(hx, headY, 0.25, 0.24, outfit, 1)
            r.ellipse(hx + 0.05, headY, 0.17, 0.15, VColor(hex: "#2E3A5C"), 1, .detail)
            r.ellipse(hx + 0.1, headY + 0.06, 0.05, 0.035, VColor.white.withAlpha(0.8), 1, .detail)
        } else {
            r.ellipse(hx, headY, 0.23, 0.22, faceSkin, 1)
            if kind == "knight" {
                r.ellipse(hx, headY + 0.02, 0.25, 0.25, outfit, 1)
                r.roundRect(hx + 0.08, headY - 0.01, 0.2, 0.07, 0.03, VColor(hex: "#2A2333"), 1, .detail)
                r.ellipse(hx + 0.14, headY - 0.01, 0.025, 0.025, VColor(hex: "#FFE9A8"), 1, .detail)
                r.add(FlatShapes.ribbon([FP(hx - 0.02, headY + 0.24), FP(hx - 0.18, headY + 0.33), FP(hx - 0.3, headY + 0.24)], 0.08, 0.04), look.accent, 1)
            } else {
                if showHair {
                    // Hair on top, in a few styles.
                    let style: Int = look.id % 3
                    r.poly([(hx - 0.24, headY + 0.02), (hx - 0.2, headY + 0.17), (hx - 0.04, headY + 0.25), (hx + 0.16, headY + 0.2),
                            (hx + 0.24, headY + 0.06), (hx + 0.14, headY + 0.1), (hx + 0.04, headY + 0.06), (hx - 0.1, headY + 0.08)],
                           hair, 1, .detail)
                    if !girlish && style == 1 {
                        for k in 0..<3 { r.poly([(hx - 0.16 + Double(k) * 0.12, headY + 0.18), (hx - 0.1 + Double(k) * 0.12, headY + 0.3), (hx - 0.04 + Double(k) * 0.12, headY + 0.18)], hair, 1, .detail) }
                    }
                    if girlish && style == 2 {
                        r.ellipse(hx - 0.22, headY + 0.12, 0.08, 0.08, hair, 1, .detail)
                        r.ellipse(hx - 0.25, headY + 0.12, 0.03, 0.03, look.accent, 1, .detail)
                    }
                }
                r.eye(hx + 0.13, headY - 0.01, 0.038, blink: look.blink, 1)
                r.eye(hx + 0.0, headY - 0.01, 0.034, blink: look.blink, 1)
                r.ellipse(hx + 0.17, headY - 0.07, 0.035, 0.022, VColor(hex: "#FF8FA3").withAlpha(0.6), 1, .detail)
                if kind == "ninja" {
                    r.poly([(hx - 0.23, headY - 0.04), (hx + 0.23, headY - 0.04), (hx + 0.18, headY - 0.17), (hx - 0.18, headY - 0.17)], outfit, 1, .detail)
                    r.add(FlatShapes.ribbon([FP(hx - 0.2, headY + 0.08), FP(hx - 0.34, headY + 0.05 + sin(look.time * 8) * 0.03), FP(hx - 0.44, headY + 0.08)], 0.04, 0.02), look.accent, 1)
                } else if kind == "wizard" {
                    r.poly([(hx - 0.02, headY - 0.1), (hx + 0.12, headY - 0.12), (hx + 0.08, headY - 0.3), (hx + 0.0, headY - 0.26)], VColor(hex: "#F4F4F0"), 1)
                } else {
                    r.smile(hx + 0.09, headY - 0.09, 0.07, 1, open: look.action == "dance" || look.action == "play")
                }
            }
        }
        if kind == "wizard" {
            r.poly([(hx - 0.27, headY + 0.12), (hx + 0.27, headY + 0.12), (hx + 0.02, headY + 0.56), (hx - 0.12, headY + 0.4)], outfit, 1)
            r.add(FlatShapes.star(hx - 0.02, headY + 0.28, 0.05, 0.02), VColor(hex: "#F2C14E"), 1, .detail)
        }
        if kind == "princess" {
            r.poly([(hx - 0.12, headY + 0.2), (hx - 0.12, headY + 0.32), (hx - 0.06, headY + 0.25), (hx, headY + 0.34), (hx + 0.06, headY + 0.25), (hx + 0.12, headY + 0.32), (hx + 0.12, headY + 0.2)], VColor(hex: "#F2C14E"), 1)
        }
        // Near side.
        if kind != "wizard" && kind != "princess" {
            let nearFoot: FP = r.limb(0.02, 0.27, 0.25, 0.065, sin(p) * swing, girlish && kind != "people" ? skin : trousers, 2)
            r.ellipse(nearFoot.x + 0.03, nearFoot.y + 0.02, 0.07, 0.04, VColor(hex: "#3A2E3A"), 2)
        } else {
            r.ellipse(0.09, 0.03, 0.08, 0.04, VColor(hex: "#3A2E3A"), 2)
        }
        let nearAngle: Double = waveArm ?? armAngle
        let hand: FP = r.limb(0.01, 0.53, 0.25, 0.055, nearAngle, kind == "astronaut" ? outfit : outfit.scaled(0.95), 2)
        r.ellipse(hand.x, hand.y, 0.05, 0.05, kind == "knight" || kind == "astronaut" ? outfit.scaled(0.9) : skin, 2)
        if kind == "knight" {
            let dir: Double = nearAngle
            r.line([(hand.x, hand.y), (hand.x + sin(dir + 1.2) * 0.45, hand.y - cos(dir + 1.2) * 0.45)], 0.04, VColor(hex: "#D7DCE4"), 2)
            r.line([(hand.x - 0.05, hand.y - 0.02), (hand.x + 0.05, hand.y + 0.02)], 0.03, VColor(hex: "#B8860B"), 2)
        }
        if kind == "wizard" {
            r.line([(hand.x, hand.y - 0.25), (hand.x + 0.02, hand.y + 0.32)], 0.03, VColor(hex: "#8B5A3C"), 2)
            r.ellipse(hand.x + 0.02, hand.y + 0.36, 0.06, 0.06, look.accent.mixed(.white, 0.3), 2)
        }
    }

    // MARK: Birds and fish

    private static func bird(_ r: inout FlatRig, look: Look) {
        let c: VColor = look.color
        let flying: Bool = ["fly", "float", "orbit", "launch", "land", "fall"].contains(look.action)
        if !flying {
            r.line([(-0.02, 0.2), (-0.04, 0.0), (0.02, 0.0)], 0.025, VColor(hex: "#E8A33D"), 0)
            r.line([(0.06, 0.2), (0.06, 0.0), (0.12, 0.0)], 0.025, VColor(hex: "#E8A33D"), 0)
        }
        r.poly([(-0.3, 0.46), (-0.55, 0.56), (-0.55, 0.38)], c.scaled(0.8), 1)
        r.ellipse(0, 0.42, 0.36, 0.26, c, 1, rot: 0.15)
        r.ellipse(0.06, 0.34, 0.2, 0.14, c.mixed(.white, 0.5), 1, .detail)
        r.ellipse(0.27, 0.66, 0.2, 0.19, c, 1)
        r.poly([(0.42, 0.7), (0.58, 0.64), (0.42, 0.6)], VColor(hex: "#F2A93B"), 1)
        r.eye(0.33, 0.7, 0.04, blink: look.blink, 1)
        let flap: Double = flying ? look.flap : 0.15
        let wingAngle: Double = flap * 0.9
        r.add(FlatShapes.ellipse(-0.06, 0.46 + flap * 0.1, 0.24, 0.12, rotation: 0.3 + wingAngle, segments: 24), c.scaled(0.88), 2)
    }

    private static func penguin(_ r: inout FlatRig, look: Look) {
        let p: Double = look.phase * 2 * Double.pi
        let waddle: Double = look.moving ? sin(p) * 0.06 : 0
        r.ellipse(-0.08, 0.03, 0.1, 0.04, VColor(hex: "#F2A93B"), 0)
        r.ellipse(0.0 + waddle, 0.47, 0.3, 0.45, VColor(hex: "#26262E"), 1)
        r.ellipse(0.08 + waddle, 0.42, 0.2, 0.34, VColor(hex: "#F4F4F0"), 1, .detail)
        r.eye(0.14 + waddle, 0.74, 0.04, blink: look.blink, 1)
        r.eye(0.02 + waddle, 0.74, 0.035, blink: look.blink, 1)
        r.poly([(0.18 + waddle, 0.68), (0.32 + waddle, 0.64), (0.18 + waddle, 0.6)], VColor(hex: "#F2A93B"), 1)
        r.ellipse(0.17 + waddle, 0.6, 0.04, 0.025, VColor(hex: "#FF8FA3").withAlpha(0.6), 1, .detail)
        r.add(FlatShapes.ellipse(-0.1 + waddle, 0.45, 0.08, 0.22, rotation: -0.3 - look.flap * 0.3, segments: 20), VColor(hex: "#26262E"), 2)
        r.ellipse(0.1, 0.03, 0.1, 0.04, VColor(hex: "#F2A93B"), 2)
    }

    private static func fish(_ r: inout FlatRig, kind: String, look: Look) {
        let c: VColor = look.color
        var length: Double = 2.0
        if kind == "whale" { length = 3 }
        if kind == "dolphin" || kind == "shark" { length = 3.1 }
        let half: Double = length / 2
        let wag: Double = sin(look.phase * 2 * Double.pi) * (kind == "whale" ? 0.12 : 0.3)
        // Tail fin.
        let tx: Double = -half * 0.82
        if kind == "whale" || kind == "dolphin" {
            r.poly([(tx + 0.1, 0.5), (tx - 0.3, 0.75 + wag * 0.5), (tx - 0.15, 0.5), (tx - 0.3, 0.25 + wag * 0.5)], c.scaled(0.85), 0)
        } else {
            r.poly([(tx + 0.12, 0.5), (tx - 0.32, 0.82 + wag * 0.4), (tx - 0.2, 0.5 + wag * 0.3), (tx - 0.32, 0.18 + wag * 0.4)], kind == "fish" ? look.accent : c.scaled(0.85), 0)
        }
        // Dorsal fin.
        if kind == "shark" {
            r.poly([(-0.25, 0.85), (0.05, 1.32), (0.25, 0.88)], c.scaled(0.85), 0)
        } else if kind == "dolphin" {
            r.poly([(-0.25, 0.85), (-0.1, 1.2), (0.15, 0.9)], c.scaled(0.85), 0)
        } else if kind == "fish" {
            r.poly([(-0.4, 0.8), (-0.1, 1.08), (0.3, 0.84)], look.accent, 0)
        }
        // Body: a teardrop from nose to tail.
        var top: [FP] = []
        var bottom: [FP] = []
        let steps = 18
        for i in 0...steps {
            let t: Double = Double(i) / Double(steps)
            let x: Double = half - t * (half - tx)
            let bulge: Double = pow(sin(Double.pi * pow(t, kind == "whale" ? 0.55 : 0.7)), 0.8)
            let hgt: Double = (kind == "whale" ? 0.52 : 0.45) * bulge + 0.04
            let sway: Double = wag * 0.12 * t * t
            top.append(FP(x, 0.5 + hgt + sway))
            bottom.append(FP(x, 0.5 - hgt * (kind == "whale" ? 0.9 : 1) + sway))
        }
        r.add(top + bottom.reversed(), c, 1)
        // Belly.
        if kind != "fish" {
            var belly: [FP] = []
            for i in 2...(steps - 3) {
                belly.append(bottom[i])
            }
            for i in stride(from: steps - 3, through: 2, by: -1) {
                let b: FP = bottom[i]
                let tp: FP = top[i]
                belly.append(FP(b.x, b.y + (tp.y - b.y) * 0.35))
            }
            r.add(belly, kind == "whale" ? c.mixed(.white, 0.45) : VColor(hex: "#EEF2F6"), 1, .detail)
        } else {
            for k in 0..<2 {
                let x: Double = 0.2 - Double(k) * 0.42
                r.ellipse(x, 0.5, 0.07, 0.34 - Double(k) * 0.05, look.accent.withAlpha(0.85), 1, .detail)
            }
        }
        if kind == "dolphin" {
            r.ellipse(half - 0.02, 0.42, 0.16, 0.08, c, 1)
        }
        if kind == "shark" {
            for k in 0..<3 { r.line([(half * 0.42 - Double(k) * 0.07, 0.62), (half * 0.38 - Double(k) * 0.07, 0.42)], 0.02, c.scaled(0.6), 1) }
            r.line([(half * 0.62, 0.38), (half * 0.92, 0.42)], 0.025, ink, 1)
        }
        r.eye(half * 0.62, 0.62, kind == "whale" ? 0.05 : 0.07, blink: look.blink, 1)
        if kind == "fish" { r.smile(half * 0.86, 0.42, 0.1, 1) }
        if kind == "whale" { r.line([(half * 0.95, 0.38), (half * 0.6, 0.32)], 0.02, ink, 1) }
        // Side fin.
        r.add(FlatShapes.ellipse(half * 0.25, 0.32, 0.18, 0.07, rotation: -0.5 + wag * 0.5, segments: 18), c.scaled(0.85), 2)
    }

    // MARK: Fantasy and friends

    private static func slime(_ r: inout FlatRig, look: Look) {
        let c: VColor = look.color
        var pts: [FP] = []
        for i in 0...20 {
            let a: Double = Double(i) / 20 * Double.pi
            let rx: Double = 0.5
            let ry: Double = 0.85
            let wobble: Double = 1 + 0.03 * sin(look.time * 5 + a * 4)
            pts.append(FP(cos(a) * rx * wobble, sin(a) * ry * wobble))
        }
        pts.append(FP(-0.5, -0.0))
        pts.append(FP(0.5, -0.0))
        r.add(pts, c.withAlpha(0.95), 1)
        r.ellipse(-0.2, 0.55, 0.08, 0.12, VColor.white.withAlpha(0.6), 1, rot: 0.4, .detail)
        r.eye(0.16, 0.38, 0.07, blink: look.blink, 1)
        r.eye(-0.06, 0.38, 0.065, blink: look.blink, 1)
        r.smile(0.06, 0.24, 0.1, 1)
    }

    private static func ghost(_ r: inout FlatRig, look: Look) {
        var pts: [FP] = []
        for i in 0...16 {
            let a: Double = Double(i) / 16 * Double.pi
            pts.append(FP(cos(a) * 0.38, 0.62 + sin(a) * 0.38))
        }
        for i in 0...12 {
            let x: Double = -0.38 + Double(i) / 12 * 0.76
            let wave: Double = sin(Double(i) * 1.6 + look.time * 6) * 0.05
            pts.append(FP(x, 0.06 + wave + (i % 2 == 0 ? 0.0 : 0.06)))
        }
        r.add(pts, VColor(hex: "#F4F6FB").withAlpha(0.92), 1)
        r.ellipse(0.12, 0.66, 0.05, 0.08, ink, 1, .detail)
        r.ellipse(-0.06, 0.66, 0.05, 0.08, ink, 1, .detail)
        r.ellipse(0.05, 0.48, 0.05, 0.06, ink, 1, .detail)
        r.ellipse(0.22, 0.54, 0.05, 0.03, VColor(hex: "#FF8FA3").withAlpha(0.6), 1, .detail)
        r.ellipse(0.38, 0.4 + sin(look.time * 3) * 0.04, 0.07, 0.05, VColor(hex: "#F4F6FB"), 2)
    }

    private static func monster(_ r: inout FlatRig, look: Look) {
        let c: VColor = look.color
        let p: Double = look.phase * 2 * Double.pi
        let swing: Double = look.moving ? 0.4 : 0
        r.limb(-0.12, 0.25, 0.22, 0.08, sin(p) * swing, c.scaled(0.8), 0)
        var fur: [FP] = []
        for i in 0..<28 {
            let a: Double = Double(i) / 28 * 2 * Double.pi
            let rr: Double = (i % 2 == 0 ? 0.42 : 0.38)
            fur.append(FP(cos(a) * rr, 0.55 + sin(a) * rr * 1.02))
        }
        r.add(fur, c, 1)
        r.poly([(-0.25, 0.85), (-0.34, 1.08), (-0.14, 0.92)], VColor(hex: "#F4F0E0"), 1)
        r.poly([(0.18, 0.92), (0.3, 1.1), (0.32, 0.86)], VColor(hex: "#F4F0E0"), 1)
        r.ellipse(0.08, 0.66, 0.13, 0.13, .white, 1, .detail)
        r.ellipse(0.12, 0.66, 0.06, 0.07, ink, 1, .detail)
        r.ellipse(0.06, 0.38, 0.2, 0.09, VColor(hex: "#3A2230"), 1, .detail)
        for k in 0..<4 { r.poly([(-0.1 + Double(k) * 0.08, 0.46), (-0.06 + Double(k) * 0.08, 0.38), (-0.02 + Double(k) * 0.08, 0.46)], .white, 1, .detail) }
        r.limb(0.12, 0.25, 0.22, 0.08, sin(p + Double.pi) * swing, c, 2)
        r.limb(0.3, 0.55, 0.25, 0.07, 0.9 + look.flap * 0.3, c, 2)
    }

    private static func robot(_ r: inout FlatRig, look: Look) {
        let metal: VColor = look.color.luminance < 0.15 ? VColor(hex: "#9AA3B2") : look.color
        let dark: VColor = metal.scaled(0.75)
        let p: Double = look.phase * 2 * Double.pi
        let swing: Double = look.moving ? 0.45 : 0
        r.limb(-0.05, 0.53, 0.24, 0.055, -sin(p) * swing, dark, 0)
        r.limb(-0.03, 0.28, 0.26, 0.07, -sin(p) * swing, dark, 0)
        r.roundRect(0, 0.42, 0.34, 0.3, 0.05, metal, 1)
        r.ellipse(0.04, 0.44, 0.05, 0.05, look.accent.mixed(.white, 0.3), 1, .detail)
        r.line([(0, 0.92), (0, 1.02)], 0.02, dark, 1)
        r.ellipse(0, 1.03, 0.035, 0.035, VColor(hex: "#FF5C5C"), 1)
        r.roundRect(0.02, 0.78, 0.36, 0.28, 0.07, metal, 1)
        r.roundRect(0.06, 0.78, 0.26, 0.16, 0.05, VColor(hex: "#1E2433"), 1, .detail)
        let glow: VColor = look.accent.mixed(VColor(hex: "#7CF5FF"), 0.5)
        if look.blink {
            r.line([(0.0, 0.78), (0.05, 0.78)], 0.02, glow, 1)
            r.line([(0.1, 0.78), (0.15, 0.78)], 0.02, glow, 1)
        } else {
            r.roundRect(0.02, 0.79, 0.05, 0.06, 0.02, glow, 1, .detail)
            r.roundRect(0.13, 0.79, 0.05, 0.06, 0.02, glow, 1, .detail)
        }
        r.limb(0.03, 0.28, 0.26, 0.07, sin(p) * swing, metal, 2)
        let wave: Double = look.action == "wave" || look.action == "dance" ? Double.pi * 0.8 + sin(look.time * 8) * 0.4 : sin(p) * swing
        let hand: FP = r.limb(0.05, 0.53, 0.24, 0.055, wave, metal, 2)
        r.ellipse(hand.x, hand.y, 0.055, 0.055, dark, 2)
    }

    private static func frog(_ r: inout FlatRig, look: Look) {
        let c: VColor = look.color
        r.ellipse(-0.25, 0.18, 0.2, 0.14, c.scaled(0.85), 0)
        r.ellipse(0, 0.32, 0.42, 0.3, c, 1)
        r.ellipse(0.06, 0.24, 0.26, 0.15, c.mixed(VColor(hex: "#F6F0B0"), 0.55), 1, .detail)
        for x in [-0.12, 0.18] {
            r.ellipse(x, 0.62, 0.13, 0.13, c, 1)
            r.ellipse(x + 0.02, 0.63, 0.09, 0.09, .white, 1, .detail)
            if look.blink {
                r.line([(x - 0.06, 0.63), (x + 0.08, 0.63)], 0.02, ink, 1)
            } else {
                r.ellipse(x + 0.04, 0.63, 0.045, 0.05, ink, 1, .detail)
            }
        }
        r.line([(-0.05, 0.4), (0.12, 0.34), (0.32, 0.4)], 0.025, ink, 1)
        r.ellipse(0.3, 0.32, 0.045, 0.03, VColor(hex: "#FF8FA3").withAlpha(0.6), 1, .detail)
        r.limb(0.22, 0.22, 0.2, 0.05, 0.3, c, 2)
        r.ellipse(-0.22, 0.16, 0.2, 0.13, c, 2)
    }

    private static func turtle(_ r: inout FlatRig, look: Look) {
        let c: VColor = look.color
        let p: Double = look.phase * 2 * Double.pi
        let swing: Double = look.moving ? 0.35 : 0
        r.limb(0.3, 0.2, 0.16, 0.06, sin(p + Double.pi) * swing, VColor(hex: "#8CC56A").scaled(0.85), 0)
        r.limb(-0.3, 0.2, 0.16, 0.06, sin(p) * swing, VColor(hex: "#8CC56A").scaled(0.85), 0)
        r.capsule(0.42, 0.32, 0.62, 0.42, 0.11, VColor(hex: "#8CC56A"), 1)
        r.eye(0.64, 0.46, 0.035, blink: look.blink, 1)
        var shell: [FP] = []
        for i in 0...20 {
            let a: Double = Double(i) / 20 * Double.pi
            shell.append(FP(cos(a) * 0.5, 0.2 + sin(a) * 0.5))
        }
        r.add(shell, c, 1)
        for k in 0..<3 {
            let x: Double = -0.25 + Double(k) * 0.25
            r.add(FlatShapes.ellipse(x, 0.42 + (k == 1 ? 0.1 : 0), 0.1, 0.09, segments: 6), c.mixed(VColor(hex: "#F2C14E"), 0.35), 1, .detail)
        }
        r.roundRect(0, 0.18, 1.0, 0.07, 0.03, c.scaled(0.75), 1)
        r.limb(0.32, 0.2, 0.16, 0.06, sin(p) * swing, VColor(hex: "#8CC56A"), 2)
        r.limb(-0.28, 0.2, 0.16, 0.06, sin(p + Double.pi) * swing, VColor(hex: "#8CC56A"), 2)
    }

    private static func butterfly(_ r: inout FlatRig, look: Look) {
        let open: Double = 0.25 + 0.75 * abs(cos(look.phase * 2 * Double.pi))
        let c: VColor = look.color
        r.add(FlatShapes.ellipse(-0.05, 0.62, 0.38 * open, 0.3, rotation: 0.5, segments: 20), c.scaled(0.8), 0)
        r.add(FlatShapes.ellipse(-0.02, 0.32, 0.26 * open, 0.2, rotation: -0.4, segments: 20), c.scaled(0.8), 0)
        r.capsule(-0.25, 0.45, 0.25, 0.52, 0.06, ink, 1)
        r.line([(0.22, 0.54), (0.36, 0.78)], 0.015, ink, 1)
        r.line([(0.2, 0.55), (0.28, 0.82)], 0.015, ink, 1)
        r.add(FlatShapes.ellipse(0.0, 0.64, 0.4 * open, 0.32, rotation: 0.4, segments: 20), c, 2)
        r.add(FlatShapes.ellipse(0.03, 0.34, 0.27 * open, 0.21, rotation: -0.35, segments: 20), c, 2)
        r.ellipse(0.0, 0.66, 0.12 * open, 0.1, look.accent, 2, .detail)
        r.ellipse(0.03, 0.34, 0.08 * open, 0.06, look.accent, 2, .detail)
    }

    // MARK: Vehicles

    private static func wheel(_ r: inout FlatRig, _ x: Double, _ y: Double, _ rad: Double, roll: Double, _ layer: Int, hub: VColor = VColor(hex: "#D7DCE4")) {
        r.ellipse(x, y, rad, rad, VColor(hex: "#2B2B33"), layer)
        r.ellipse(x, y, rad * 0.55, rad * 0.55, hub, layer, .detail)
        for k in 0..<3 {
            let a: Double = -roll + Double(k) * 2 * Double.pi / 3
            r.line([(x, y), (x + cos(a) * rad * 0.5, y + sin(a) * rad * 0.5)], rad * 0.12, hub.scaled(0.6), layer)
        }
    }

    private static func car(_ r: inout FlatRig, kind: String, look: Look) {
        let c: VColor = look.color
        let glass: VColor = VColor(hex: "#BFE6FA")
        let bob: Double = look.moving ? sin(look.time * 18) * 0.005 : 0
        switch kind {
        case "bus":
            r.roundRect(0, 0.56 + bob, 3.3, 0.8, 0.14, c, 1)
            for k in 0..<6 { r.roundRect(-1.25 + Double(k) * 0.42, 0.7 + bob, 0.32, 0.26, 0.05, glass, 1, .detail) }
            r.roundRect(1.5, 0.6 + bob, 0.22, 0.5, 0.05, glass, 1, .detail)
            r.line([(-1.6, 0.42 + bob), (1.6, 0.42 + bob)], 0.05, look.accent, 1)
            wheel(&r, -1.0, 0.16, 0.16, roll: look.roll, 2)
            wheel(&r, 1.05, 0.16, 0.16, roll: look.roll, 2)
        case "truck":
            r.roundRect(-0.35, 0.62 + bob, 1.6, 0.86, 0.06, look.accent.mixed(.white, 0.5), 1)
            r.roundRect(0.78, 0.5 + bob, 0.66, 0.66, 0.12, c, 1)
            r.roundRect(0.9, 0.62 + bob, 0.3, 0.24, 0.05, glass, 1, .detail)
            r.ellipse(1.1, 0.32 + bob, 0.05, 0.05, VColor(hex: "#FFE27A"), 1, .detail)
            wheel(&r, -0.75, 0.17, 0.17, roll: look.roll, 2)
            wheel(&r, 0.75, 0.17, 0.17, roll: look.roll, 2)
        default:
            r.poly([(-0.55, 0.55 + bob), (-0.35, 0.92 + bob), (0.4, 0.92 + bob), (0.75, 0.55 + bob)], c.scaled(0.95), 1)
            r.poly([(-0.42, 0.58 + bob), (-0.28, 0.84 + bob), (0.08, 0.84 + bob), (0.08, 0.58 + bob)], glass, 1, .detail)
            r.poly([(0.16, 0.58 + bob), (0.16, 0.84 + bob), (0.36, 0.84 + bob), (0.58, 0.58 + bob)], glass, 1, .detail)
            r.roundRect(0, 0.4 + bob, 3.0, 0.42, 0.16, c, 1)
            r.line([(-1.35, 0.42 + bob), (1.3, 0.42 + bob)], 0.04, look.accent, 1)
            r.ellipse(1.42, 0.46 + bob, 0.07, 0.05, VColor(hex: "#FFE27A"), 1, .detail)
            r.ellipse(-1.45, 0.46 + bob, 0.05, 0.05, VColor(hex: "#FF4D4D"), 1, .detail)
            wheel(&r, -0.95, 0.2, 0.2, roll: look.roll, 2)
            wheel(&r, 0.95, 0.2, 0.2, roll: look.roll, 2)
        }
    }

    private static func train(_ r: inout FlatRig, look: Look) {
        let c: VColor = look.color
        r.roundRect(-1.2, 0.5, 1.5, 0.62, 0.08, look.accent, 1)
        for k in 0..<3 { r.roundRect(-1.7 + Double(k) * 0.48, 0.6, 0.3, 0.22, 0.04, VColor(hex: "#BFE6FA"), 1, .detail) }
        r.capsule(0.3, 0.5, 1.6, 0.5, 0.26, c, 1)
        r.roundRect(0.35, 0.68, 0.55, 0.62, 0.06, c.scaled(0.85), 1)
        r.roundRect(0.35, 0.78, 0.3, 0.22, 0.04, VColor(hex: "#BFE6FA"), 1, .detail)
        r.roundRect(1.25, 0.9, 0.16, 0.32, 0.03, VColor(hex: "#2B2B33"), 1)
        r.poly([(1.82, 0.12), (2.0, 0.12), (1.82, 0.38)], VColor(hex: "#D9443B"), 1)
        for x in [-1.6, -0.8, 0.5, 1.0, 1.45] { wheel(&r, x, 0.15, 0.15, roll: look.roll, 2, hub: VColor(hex: "#D9443B")) }
    }

    private static func bike(_ r: inout FlatRig, kind: String, look: Look) {
        let c: VColor = look.color
        let motor: Bool = kind == "motorcycle"
        let rad: Double = motor ? 0.26 : 0.3
        wheel(&r, -0.55, rad, rad, roll: look.roll, 1)
        wheel(&r, 0.55, rad, rad, roll: look.roll, 1)
        if motor {
            r.roundRect(0.0, 0.52, 0.8, 0.28, 0.12, c, 2)
            r.roundRect(-0.25, 0.7, 0.45, 0.1, 0.05, VColor(hex: "#2B2B33"), 2)
            r.ellipse(0.48, 0.66, 0.07, 0.07, VColor(hex: "#FFE27A"), 2)
            r.line([(0.3, 0.6), (0.55, rad)], 0.05, VColor(hex: "#9AA3B2"), 2)
        } else {
            r.line([(-0.55, rad), (-0.1, rad), (0.3, 0.72), (-0.2, 0.72), (-0.1, rad)], 0.045, c, 2)
            r.line([(0.3, 0.72), (0.55, rad)], 0.045, c, 2)
            r.line([(-0.24, 0.8), (-0.1, 0.8)], 0.06, VColor(hex: "#2B2B33"), 2)
            r.line([(0.26, 0.84), (0.38, 0.86)], 0.05, VColor(hex: "#2B2B33"), 2)
        }
    }

    private static func airplane(_ r: inout FlatRig, look: Look) {
        let c: VColor = look.color
        r.poly([(-0.2, 0.42), (-0.55, 0.05), (-0.25, 0.05), (0.25, 0.42)], c.scaled(0.8), 0)
        r.poly([(-1.4, 0.5), (-1.62, 1.0), (-1.4, 1.0), (-1.1, 0.55)], look.accent, 1)
        r.capsule(-1.5, 0.48, 1.45, 0.48, 0.22, c, 1)
        for k in 0..<6 { r.ellipse(-0.6 + Double(k) * 0.3, 0.54, 0.06, 0.06, VColor(hex: "#BFE6FA"), 1, .detail) }
        r.poly([(1.2, 0.56), (1.5, 0.5), (1.3, 0.62)], VColor(hex: "#BFE6FA"), 1, .detail)
        r.line([(-1.5, 0.42), (1.3, 0.42)], 0.04, look.accent, 1)
        r.poly([(-0.25, 0.5), (-0.65, 0.98), (-0.35, 0.98), (0.2, 0.52)], c.scaled(0.95), 2)
    }

    private static func helicopter(_ r: inout FlatRig, look: Look) {
        let c: VColor = look.color
        r.line([(-0.2, 0.08), (0.7, 0.08)], 0.04, VColor(hex: "#3A3A44"), 0)
        r.capsule(-1.4, 0.62, -0.3, 0.55, 0.08, c, 1)
        r.ellipse(-1.4, 0.68, 0.04, 0.22 * abs(cos(look.time * 40)) + 0.03, VColor(hex: "#3A3A44").withAlpha(0.6), 1)
        r.ellipse(0.15, 0.5, 0.62, 0.36, c, 1)
        r.ellipse(0.45, 0.58, 0.28, 0.2, VColor(hex: "#BFE6FA"), 1, .detail)
        r.line([(0.15, 0.86), (0.15, 0.98)], 0.04, VColor(hex: "#3A3A44"), 1)
        let blade: Double = 1.4 * abs(cos(look.time * 25))
        r.ellipse(0.15, 0.99, blade + 0.1, 0.03, VColor(hex: "#3A3A44").withAlpha(0.75), 2)
        r.line([(-0.1, 0.16), (-0.05, 0.08)], 0.03, VColor(hex: "#3A3A44"), 2)
        r.line([(0.45, 0.16), (0.5, 0.08)], 0.03, VColor(hex: "#3A3A44"), 2)
    }

    private static func rocket(_ r: inout FlatRig, look: Look) {
        let c: VColor = look.color.luminance > 0.85 ? VColor(hex: "#F4F4F0") : look.color
        let fin: VColor = look.accent
        r.poly([(-0.07, 0.25), (-0.16, 0.02), (-0.07, 0.08)], fin, 0)
        r.capsule(0, 0.12, 0, 0.72, 0.075, c, 1)
        r.poly([(-0.075, 0.72), (0, 0.98), (0.075, 0.72)], fin, 1)
        r.ellipse(0, 0.6, 0.04, 0.04, VColor(hex: "#5E7FA3"), 1, .detail)
        r.ellipse(0, 0.6, 0.026, 0.026, VColor(hex: "#BFE6FA"), 1, .detail)
        r.line([(-0.075, 0.38), (0.075, 0.38)], 0.012, fin, 1)
        r.roundRect(0, 0.06, 0.09, 0.08, 0.02, VColor(hex: "#5A5F6A"), 1)
        r.poly([(0.07, 0.25), (0.16, 0.02), (0.07, 0.08)], fin, 2)
    }

    private static func spaceship(_ r: inout FlatRig, look: Look) {
        let c: VColor = look.color.luminance < 0.15 ? VColor(hex: "#B8C0CC") : look.color
        r.ellipse(0, 0.62, 0.5, 0.34, VColor(hex: "#9FE3FF").withAlpha(0.85), 1)
        r.ellipse(-0.1, 0.72, 0.12, 0.08, VColor.white.withAlpha(0.7), 1, .detail)
        r.ellipse(0, 0.42, 1.55, 0.26, c, 1)
        r.ellipse(0, 0.34, 1.1, 0.12, c.scaled(0.75), 1, .detail)
        for k in 0..<7 {
            let x: Double = -1.2 + Double(k) * 0.4
            let on: Bool = (Int(look.time * 6) + k) % 3 == 0
            r.ellipse(x, 0.42, 0.06, 0.05, on ? VColor(hex: "#FFE27A") : look.accent, 1, .detail)
        }
    }

    private static func boat(_ r: inout FlatRig, look: Look) {
        let c: VColor = look.color
        r.line([(0.0, 0.32), (0.0, 1.0)], 0.03, VColor(hex: "#8B5A3C"), 0)
        r.poly([(0.04, 0.95), (0.04, 0.4), (0.6, 0.42)], VColor(hex: "#F4F4F0"), 0)
        r.poly([(-0.04, 0.85), (-0.04, 0.42), (-0.45, 0.42)], look.accent.mixed(.white, 0.4), 0)
        r.poly([(-0.75, 0.38), (0.8, 0.38), (0.55, 0.06), (-0.6, 0.06)], c, 1)
        r.line([(-0.72, 0.3), (0.76, 0.3)], 0.04, look.accent, 1)
        r.ellipse(0.25, 0.22, 0.04, 0.04, VColor(hex: "#BFE6FA"), 1, .detail)
        r.ellipse(-0.1, 0.22, 0.04, 0.04, VColor(hex: "#BFE6FA"), 1, .detail)
    }

    private static func submarine(_ r: inout FlatRig, look: Look) {
        let c: VColor = look.color
        r.ellipse(-1.75, 0.5, 0.06, 0.25 * abs(cos(look.time * 12)) + 0.04, VColor(hex: "#5A5F6A"), 0)
        r.capsule(-1.4, 0.5, 1.4, 0.5, 0.38, c, 1)
        r.roundRect(0.1, 0.95, 0.6, 0.3, 0.1, c, 1)
        r.line([(0.3, 1.1), (0.3, 1.28), (0.45, 1.28)], 0.05, VColor(hex: "#5A5F6A"), 1)
        for k in 0..<3 {
            let x: Double = -0.6 + Double(k) * 0.55
            r.ellipse(x, 0.52, 0.12, 0.12, VColor(hex: "#5A5F6A"), 1, .detail)
            r.ellipse(x, 0.52, 0.085, 0.085, VColor(hex: "#BFE6FA"), 1, .detail)
        }
    }

    private static func balloon(_ r: inout FlatRig, look: Look) {
        let c: VColor = look.color
        r.line([(-0.18, 0.18), (-0.3, 0.42)], 0.012, VColor(hex: "#5E3B26"), 0)
        r.line([(0.18, 0.18), (0.3, 0.42)], 0.012, VColor(hex: "#5E3B26"), 0)
        var env: [FP] = []
        for i in 0..<36 {
            let a: Double = Double(i) / 36 * 2 * Double.pi
            let rx: Double = 0.37
            let ry: Double = 0.34
            let pinch: Double = sin(a) < 0 ? 1 - 0.45 * pow(-sin(a), 2) : 1
            env.append(FP(cos(a) * rx * pinch, 0.68 + sin(a) * ry))
        }
        r.add(env, c, 1)
        for k in 0..<2 {
            let x: Double = -0.12 + Double(k) * 0.24
            r.add(FlatShapes.ellipse(x, 0.7, 0.05, 0.3, segments: 20), look.accent, 1, .detail)
        }
        r.ellipse(-0.17, 0.8, 0.05, 0.08, VColor.white.withAlpha(0.45), 1, rot: 0.3, .detail)
        r.roundRect(0, 0.1, 0.24, 0.16, 0.03, VColor(hex: "#A0703F"), 2)
    }

    private static func kite(_ r: inout FlatRig, look: Look) {
        let c: VColor = look.color
        var tail: [(Double, Double)] = []
        for i in 0...8 {
            let t: Double = Double(i) / 8
            tail.append((-t * 0.5, 0.3 - t * 0.3 + sin(t * 8 + look.time * 5) * 0.05))
        }
        r.line(tail, 0.012, ink, 0)
        r.poly([(0, 1.0), (0.3, 0.6), (0, 0.15), (-0.3, 0.6)], c, 1)
        r.poly([(0, 1.0), (0.3, 0.6), (0, 0.6)], look.accent, 1, .detail)
        r.poly([(0, 0.15), (-0.3, 0.6), (0, 0.6)], look.accent, 1, .detail)
    }

    // MARK: Things

    private static func ball(_ r: inout FlatRig, look: Look) {
        let c: VColor = look.color
        r.ellipse(0, 0.5, 0.5, 0.5, c, 1)
        let a: Double = -look.roll
        var band: [FP] = []
        for i in 0..<16 {
            let t: Double = Double(i) / 16 * 2 * Double.pi
            let x: Double = cos(t) * 0.5
            let y: Double = sin(t) * 0.14
            band.append(FP(x * cos(a) - y * sin(a), 0.5 + x * sin(a) + y * cos(a)))
        }
        r.add(band, look.accent, 1, .detail)
        r.ellipse(-0.18, 0.7, 0.12, 0.08, VColor.white.withAlpha(0.55), 1, rot: 0.6, .detail)
    }

    private static func star(_ r: inout FlatRig, look: Look) {
        let c: VColor = look.color.luminance < 0.3 ? VColor(hex: "#FFD84D") : look.color
        r.add(FlatShapes.star(0, 0.5, 0.52, 0.24, rotation: sin(look.time * 2) * 0.1).map { FP($0.x, 1 - $0.y) }, c, 1)
        r.eye(0.1, 0.55, 0.05, blink: look.blink, 1)
        r.eye(-0.1, 0.55, 0.05, blink: look.blink, 1)
        r.smile(0, 0.42, 0.1, 1)
    }

    private static func planet(_ r: inout FlatRig, look: Look) {
        let c: VColor = look.color
        r.add(FlatShapes.ellipse(0, 0.5, 0.85, 0.16, rotation: -0.2, segments: 40), VColor(hex: "#E8D3A8").withAlpha(0.85), 0)
        r.ellipse(0, 0.5, 0.5, 0.5, c, 1)
        for k in 0..<3 {
            let y: Double = 0.3 + Double(k) * 0.18
            r.add(FlatShapes.ellipse(0, y, 0.48 - abs(y - 0.5) * 0.7, 0.04, segments: 24), look.accent.withAlpha(0.7), 1, .detail)
        }
        var front: [FP] = []
        for i in 0...20 {
            let a: Double = Double(i) / 20 * Double.pi
            let x: Double = cos(a) * 0.85
            let y: Double = -sin(a) * 0.16
            front.append(FP(x * cos(-0.2) - y * sin(-0.2), 0.5 + x * sin(-0.2) + y * cos(-0.2)))
        }
        r.line(front.map { ($0.x, $0.y) }, 0.05, VColor(hex: "#F2E2BE"), 2)
    }

    private static func flower(_ r: inout FlatRig, look: Look) {
        let sway: Double = sin(look.time * 1.6 + Double(look.id)) * 0.04
        r.line([(0, 0), (sway * 0.5, 0.4), (sway, 0.68)], 0.035, VColor(hex: "#4E9A3E"), 0)
        r.ellipse(0.08, 0.25, 0.09, 0.04, VColor(hex: "#5BB04A"), 0, rot: 0.5)
        for k in 0..<6 {
            let a: Double = Double(k) / 6 * 2 * Double.pi
            r.ellipse(sway + cos(a) * 0.12, 0.76 + sin(a) * 0.12, 0.09, 0.09, look.color, 1)
        }
        r.ellipse(sway, 0.76, 0.08, 0.08, VColor(hex: "#F7D046"), 1, .detail)
    }

    private static func tree(_ r: inout FlatRig, look: Look) {
        let leaf: VColor = look.color.luminance > 0.75 || look.color.luminance < 0.08 ? VColor(hex: "#4CAF50") : look.color
        r.poly([(-0.06, 0), (0.06, 0), (0.05, 0.5), (-0.05, 0.5)], VColor(hex: "#8B5A3C"), 1)
        r.ellipse(-0.16, 0.6, 0.2, 0.18, leaf.scaled(0.9), 1)
        r.ellipse(0.16, 0.62, 0.2, 0.18, leaf.scaled(0.95), 1)
        r.ellipse(0, 0.8, 0.24, 0.2, leaf, 1)
        r.ellipse(-0.06, 0.86, 0.08, 0.05, leaf.mixed(.white, 0.3), 1, .detail)
    }

    private static func house(_ r: inout FlatRig, look: Look) {
        let wall: VColor = look.color.luminance < 0.2 ? VColor(hex: "#F2E6D0") : look.color.mixed(.white, 0.35)
        r.roundRect(0.3, 0.82, 0.12, 0.25, 0.02, VColor(hex: "#9C5B43"), 0)
        r.roundRect(0, 0.3, 0.8, 0.6, 0.02, wall, 1)
        r.poly([(-0.5, 0.58), (0, 1.0), (0.5, 0.58)], look.accent, 1)
        r.roundRect(0, 0.17, 0.18, 0.34, 0.04, VColor(hex: "#8B5A3C"), 1, .detail)
        r.roundRect(-0.25, 0.38, 0.16, 0.14, 0.02, VColor(hex: "#BFE6FA"), 1, .detail)
        r.roundRect(0.25, 0.38, 0.16, 0.14, 0.02, VColor(hex: "#BFE6FA"), 1, .detail)
    }

    private static func castle(_ r: inout FlatRig, look: Look) {
        let stone: VColor = VColor(hex: "#C9C4BC")
        let roof: VColor = look.accent
        for x in [-0.55, 0.55] {
            r.roundRect(x, 0.35, 0.22, 0.7, 0.01, stone.scaled(0.9), 0)
            r.poly([(x - 0.14, 0.7), (x, 0.92), (x + 0.14, 0.7)], roof, 0)
        }
        r.roundRect(0, 0.28, 0.9, 0.56, 0.01, stone, 1)
        for k in 0..<5 { r.roundRect(-0.36 + Double(k) * 0.18, 0.59, 0.09, 0.06, 0.01, stone, 1) }
        r.roundRect(0, 0.45, 0.3, 0.9, 0.01, stone, 1)
        r.poly([(-0.18, 0.88), (0, 1.0), (0.18, 0.88)], roof, 1)
        r.roundRect(0, 0.1, 0.14, 0.2, 0.06, VColor(hex: "#5E3B26"), 1, .detail)
        r.roundRect(0, 0.6, 0.07, 0.1, 0.03, VColor(hex: "#2A2333"), 1, .detail)
        r.line([(0, 1.0), (0, 1.1)], 0.01, ink, 1)
        r.poly([(0, 1.1), (0.08, 1.08 + sin(look.time * 4) * 0.01), (0, 1.05)], VColor(hex: "#E8413B"), 1, .detail)
    }
}
