import Foundation

// Small building blocks shared by every part of the video generator: colours, a
// deterministic random generator, smooth noise and 3D points. Everything here is plain
// Swift (no Apple frameworks) so the whole generator can be tested on any platform.

/// A colour with components in 0…1.
public struct VColor: Codable, Equatable {
    public var r: Double
    public var g: Double
    public var b: Double
    public var a: Double

    public init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    /// "#RRGGBB" or "RRGGBB".
    public init(hex: String, alpha: Double = 1) {
        var s = hex
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt32(s, radix: 16) ?? 0
        r = Double((v >> 16) & 0xFF) / 255
        g = Double((v >> 8) & 0xFF) / 255
        b = Double(v & 0xFF) / 255
        a = alpha
    }

    public static let white = VColor(1, 1, 1)
    public static let black = VColor(0, 0, 0)
    public static let clear = VColor(0, 0, 0, 0)

    /// Linear blend towards `other` (t = 0 → self, 1 → other).
    public func mixed(_ other: VColor, _ t: Double) -> VColor {
        let k: Double = Swift.min(Swift.max(t, 0), 1)
        return VColor(r + (other.r - r) * k, g + (other.g - g) * k, b + (other.b - b) * k, a + (other.a - a) * k)
    }

    /// Brighter (> 1) or darker (< 1), clamped.
    public func scaled(_ f: Double) -> VColor {
        VColor(Swift.min(r * f, 1), Swift.min(g * f, 1), Swift.min(b * f, 1), a)
    }

    public func withAlpha(_ alpha: Double) -> VColor { VColor(r, g, b, alpha) }

    /// Perceived brightness (0…1).
    public var luminance: Double { 0.2126 * r + 0.7152 * g + 0.0722 * b }

    /// 8-bit components (for pixel buffers).
    public var bytes: (UInt8, UInt8, UInt8, UInt8) {
        func q(_ v: Double) -> UInt8 { unitByte(v) }
        return (q(r), q(g), q(b), q(a))
    }

    public var hexString: String {
        let c = bytes
        return String(format: "#%02X%02X%02X", c.0, c.1, c.2)
    }

    /// The colour a name in a request stands for ("red", "navy", "gold", …; the design
    /// vocabulary's keys). Unknown names give nil.
    public static func named(_ name: String) -> VColor? {
        guard let hex = Self.palette[name.lowercased()] else { return nil }
        return VColor(hex: hex)
    }

    public static let palette: [String: String] = [
        "red": "#E8413B", "maroon": "#8C2A3C", "orange": "#F28C28", "yellow": "#F7D046", "lime": "#A6D84A",
        "green": "#4CAF50", "darkgreen": "#2E6B34", "teal": "#1FA59A", "cyan": "#5BC8F0", "blue": "#3A78E0",
        "navy": "#24396E", "purple": "#8E5BD6", "pink": "#F27BAA", "white": "#F4F4F0", "black": "#26262B",
        "gray": "#8C8F96", "darkgray": "#4B4E55", "silver": "#C3C7CE", "gold": "#E2B33C", "brown": "#8B5A3C",
        "beige": "#E8D8B8",
    ]
}

/// Deterministic random numbers (SplitMix64): the same seed always gives the same video.
public struct VideoRandom {
    private var state: UInt64

    public init(_ seed: UInt64) { state = seed ^ 0x5DEE_CE66_D1CE_4E5B }

    public mutating func next() -> UInt64 {
        state = state &+ 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Uniform in 0..<1.
    public mutating func unit() -> Double { Double(next() >> 11) / Double(UInt64(1) << 53) }

    /// Uniform in lo..<hi.
    public mutating func range(_ lo: Double, _ hi: Double) -> Double { lo + (hi - lo) * unit() }

    /// 0..<n.
    public mutating func int(_ n: Int) -> Int { n <= 1 ? 0 : Int(next() % UInt64(n)) }

    public mutating func chance(_ p: Double) -> Bool { unit() < p }

    public mutating func pick<T>(_ items: [T]) -> T { items[int(items.count)] }

    /// FNV-1a: a stable seed from text (unlike `hashValue`, the same on every launch).
    public static func seed(_ text: String) -> UInt64 {
        var h: UInt64 = 0xCBF2_9CE4_8422_2325
        for b in text.utf8 {
            h ^= UInt64(b)
            h = h &* 0x0000_0100_0000_01B3
        }
        return h
    }

    /// A stateless hash of integers to 0…1 (for noise and per-element variation).
    public static func hash(_ x: Int, _ y: Int, _ seed: UInt64) -> Double {
        var h: UInt64 = seed &+ UInt64(bitPattern: Int64(x)) &* 0x9E37_79B9_7F4A_7C15
        h = h ^ (UInt64(bitPattern: Int64(y)) &* 0xC2B2_AE3D_27D4_EB4F)
        h = (h ^ (h >> 31)) &* 0xBF58_476D_1CE4_E5B9
        h = (h ^ (h >> 29)) &* 0x94D0_49BB_1331_11EB
        h = h ^ (h >> 32)
        return Double(h & 0xFFFFFF) / Double(0xFFFFFF)
    }
}

/// Smooth value noise and fractal sums of it (for terrain, clouds and textures).
public enum VideoNoise {
    /// Value noise in 0…1 with smooth interpolation.
    public static func value(_ x: Double, _ y: Double, seed: UInt64) -> Double {
        let xf: Double = x.rounded(.down)
        let yf: Double = y.rounded(.down)
        let xi = Int(xf)
        let yi = Int(yf)
        let tx: Double = smooth(x - xf)
        let ty: Double = smooth(y - yf)
        let a: Double = VideoRandom.hash(xi, yi, seed)
        let b: Double = VideoRandom.hash(xi + 1, yi, seed)
        let c: Double = VideoRandom.hash(xi, yi + 1, seed)
        let d: Double = VideoRandom.hash(xi + 1, yi + 1, seed)
        let top: Double = a + (b - a) * tx
        let bottom: Double = c + (d - c) * tx
        return top + (bottom - top) * ty
    }

    /// Fractal (fBm) noise in about 0…1.
    public static func fractal(_ x: Double, _ y: Double, octaves: Int = 4, seed: UInt64) -> Double {
        var sum: Double = 0
        var amplitude: Double = 0.5
        var frequency: Double = 1
        var total: Double = 0
        for o in 0..<Swift.max(octaves, 1) {
            let n: Double = value(x * frequency, y * frequency, seed: seed &+ UInt64(o) &* 7919)
            sum += n * amplitude
            total += amplitude
            amplitude *= 0.5
            frequency *= 2.03
        }
        return sum / total
    }

    /// Ridged noise (sharp crests, for mountains) in 0…1.
    public static func ridged(_ x: Double, _ y: Double, octaves: Int = 4, seed: UInt64) -> Double {
        var sum: Double = 0
        var amplitude: Double = 0.5
        var frequency: Double = 1
        var total: Double = 0
        for o in 0..<Swift.max(octaves, 1) {
            let n: Double = value(x * frequency, y * frequency, seed: seed &+ UInt64(o) &* 104_729)
            let r: Double = 1 - abs(n * 2 - 1)
            sum += r * r * amplitude
            total += amplitude
            amplitude *= 0.5
            frequency *= 2.1
        }
        return sum / total
    }

    public static func smooth(_ t: Double) -> Double { t * t * (3 - 2 * t) }
}

/// A point or direction in the video world: x to the right, y up, z towards the camera
/// (metres). Named methods instead of operators keep type-checking fast on every compiler.
public struct P3: Codable, Equatable {
    public var x: Double
    public var y: Double
    public var z: Double

    public init(_ x: Double, _ y: Double, _ z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    public static let zero = P3(0, 0, 0)

    public func plus(_ o: P3) -> P3 { P3(x + o.x, y + o.y, z + o.z) }
    public func minus(_ o: P3) -> P3 { P3(x - o.x, y - o.y, z - o.z) }
    public func times(_ s: Double) -> P3 { P3(x * s, y * s, z * s) }
    public func lerp(_ o: P3, _ t: Double) -> P3 { P3(x + (o.x - x) * t, y + (o.y - y) * t, z + (o.z - z) * t) }
    public var length: Double { (x * x + y * y + z * z).squareRoot() }
    public var horizontalLength: Double { (x * x + z * z).squareRoot() }
    public func normalized() -> P3 {
        let l: Double = length
        return l > 1e-9 ? times(1 / l) : P3(0, 0, 0)
    }
    public func distance(_ o: P3) -> Double { minus(o).length }
}

/// Easing curves for keyframes and camera moves.
public enum Ease: String, Codable, CaseIterable {
    case linear, easeIn, easeOut, easeInOut, smooth, backOut, bounceOut

    public func apply(_ t: Double) -> Double {
        let x: Double = Swift.min(Swift.max(t, 0), 1)
        switch self {
        case .linear: return x
        case .easeIn: return x * x * x
        case .easeOut:
            let u: Double = 1 - x
            return 1 - u * u * u
        case .easeInOut:
            if x < 0.5 { return 4 * x * x * x }
            let u: Double = -2 * x + 2
            return 1 - u * u * u / 2
        case .smooth: return x * x * (3 - 2 * x)
        case .backOut:
            let c1: Double = 1.70158
            let c3: Double = c1 + 1
            let u: Double = x - 1
            return 1 + c3 * u * u * u + c1 * u * u
        case .bounceOut:
            let n1: Double = 7.5625
            let d1: Double = 2.75
            if x < 1 / d1 { return n1 * x * x }
            if x < 2 / d1 {
                let u: Double = x - 1.5 / d1
                return n1 * u * u + 0.75
            }
            if x < 2.5 / d1 {
                let u: Double = x - 2.25 / d1
                return n1 * u * u + 0.9375
            }
            let u: Double = x - 2.625 / d1
            return n1 * u * u + 0.984375
        }
    }
}

extension Double {
    /// Clamp into lo…hi.
    public func clamped(_ lo: Double, _ hi: Double) -> Double { Swift.min(Swift.max(self, lo), hi) }
}
