import Foundation

/// Stereo floating-point audio, the working format of the soundtrack (−1…1).
public struct AudioBuffer: Equatable {
    public let sampleRate: Int
    public var left: [Float]
    public var right: [Float]

    public init(sampleRate: Int, frames: Int) {
        self.sampleRate = sampleRate
        let n: Int = Swift.max(frames, 0)
        left = [Float](repeating: 0, count: n)
        right = [Float](repeating: 0, count: n)
    }

    public init(sampleRate: Int, seconds: Double) {
        self.init(sampleRate: sampleRate, frames: Int((seconds * Double(sampleRate)).rounded(.up)))
    }

    public var frames: Int { left.count }
    public var duration: Double { Double(frames) / Double(sampleRate) }

    /// Constant-power gains for a pan position (−1 left … 1 right).
    public static func panGains(_ pan: Double) -> (Float, Float) {
        let p: Double = pan.clamped(-1, 1)
        let angle: Double = (p + 1) * Double.pi / 4
        return (Float(cos(angle)), Float(sin(angle)))
    }

    /// Adds a mono signal starting at frame `start`.
    public mutating func add(_ mono: [Float], at start: Int, gain: Double, pan: Double = 0) {
        let n: Int = mono.count
        let lo: Int = Swift.max(0, start)
        let hi: Int = Swift.min(frames, start + n)
        guard hi > lo else { return }
        let (pl, pr) = AudioBuffer.panGains(pan)
        let gl: Float = pl * Float(gain)
        let gr: Float = pr * Float(gain)
        mono.withUnsafeBufferPointer { src in
            left.withUnsafeMutableBufferPointer { l in
                right.withUnsafeMutableBufferPointer { r in
                    for i in lo..<hi {
                        let v: Float = src[i - start]
                        l[i] += v * gl
                        r[i] += v * gr
                    }
                }
            }
        }
    }

    /// Adds another stereo buffer (same rate) starting at frame `start`.
    public mutating func add(_ other: AudioBuffer, at start: Int = 0, gain: Double = 1) {
        let lo: Int = Swift.max(0, start)
        let hi: Int = Swift.min(frames, start + other.frames)
        guard hi > lo else { return }
        let g: Float = Float(gain)
        other.left.withUnsafeBufferPointer { ol in
            other.right.withUnsafeBufferPointer { orr in
                left.withUnsafeMutableBufferPointer { l in
                    right.withUnsafeMutableBufferPointer { r in
                        for i in lo..<hi {
                            l[i] += ol[i - start] * g
                            r[i] += orr[i - start] * g
                        }
                    }
                }
            }
        }
    }

    /// Multiplies by a gain curve sampled every `step` frames (linear in between).
    public mutating func applyGain(points: [Float], step: Int) {
        guard !points.isEmpty, step > 0 else { return }
        let n: Int = frames
        points.withUnsafeBufferPointer { g in
            left.withUnsafeMutableBufferPointer { l in
                right.withUnsafeMutableBufferPointer { r in
                    for i in 0..<n {
                        let k: Int = i / step
                        let a: Float = g[Swift.min(k, g.count - 1)]
                        let b: Float = g[Swift.min(k + 1, g.count - 1)]
                        let f: Float = Float(i - k * step) / Float(step)
                        let v: Float = a + (b - a) * f
                        l[i] *= v
                        r[i] *= v
                    }
                }
            }
        }
    }

    /// Fades the first and last moments to silence (no clicks at the cut).
    public mutating func fade(inSeconds: Double, outSeconds: Double) {
        let n: Int = frames
        let fi: Int = Swift.min(n, Int(inSeconds * Double(sampleRate)))
        let fo: Int = Swift.min(n, Int(outSeconds * Double(sampleRate)))
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                if fi > 0 {
                    for i in 0..<fi {
                        let g: Float = Float(i) / Float(fi)
                        l[i] *= g
                        r[i] *= g
                    }
                }
                if fo > 0 {
                    for k in 0..<fo {
                        let i: Int = n - 1 - k
                        let g: Float = Float(k) / Float(fo)
                        l[i] *= g * g
                        r[i] *= g * g
                    }
                }
            }
        }
    }

    public var peak: Float {
        var m: Float = 0
        left.withUnsafeBufferPointer { l in
            for v in l { let a: Float = Swift.abs(v); if a > m { m = a } }
        }
        right.withUnsafeBufferPointer { r in
            for v in r { let a: Float = Swift.abs(v); if a > m { m = a } }
        }
        return m
    }

    /// Root-mean-square level over a range of frames (both channels).
    public func rms(from start: Int = 0, to end: Int? = nil) -> Float {
        let lo: Int = Swift.max(0, start)
        let hi: Int = Swift.min(frames, end ?? frames)
        guard hi > lo else { return 0 }
        var sum: Double = 0
        left.withUnsafeBufferPointer { l in
            right.withUnsafeBufferPointer { r in
                for i in lo..<hi {
                    let a: Double = Double(l[i])
                    let b: Double = Double(r[i])
                    sum += a * a + b * b
                }
            }
        }
        return Float((sum / Double(2 * (hi - lo))).squareRoot())
    }

    /// Scales so the loudest sample reaches `target` (only quieter if `onlyDown`).
    public mutating func normalize(peak target: Float, onlyDown: Bool = false) {
        let p: Float = peak
        guard p > 1e-6 else { return }
        var g: Float = target / p
        if onlyDown && g > 1 { g = 1 }
        scale(g)
    }

    public mutating func scale(_ g: Float) {
        left.withUnsafeMutableBufferPointer { l in
            for i in 0..<l.count { l[i] *= g }
        }
        right.withUnsafeMutableBufferPointer { r in
            for i in 0..<r.count { r[i] *= g }
        }
    }

    /// A smooth peak limiter: instant attack (a short look-ahead), slow release.
    public mutating func limit(ceiling: Float = 0.89, releaseSeconds: Double = 0.12) {
        let n: Int = frames
        guard n > 0 else { return }
        let look: Int = Swift.max(1, sampleRate / 500)
        // Peak envelope of both channels with look-ahead.
        var need = [Float](repeating: 1, count: n)
        left.withUnsafeBufferPointer { l in
            right.withUnsafeBufferPointer { r in
                need.withUnsafeMutableBufferPointer { g in
                    for i in 0..<n {
                        let a: Float = Swift.max(Swift.abs(l[i]), Swift.abs(r[i]))
                        if a > ceiling {
                            let want: Float = ceiling / a
                            let from: Int = Swift.max(0, i - look)
                            for j in from...i where g[j] > want {
                                // Ramp down over the look-ahead so the gain change is not a click.
                                let f: Float = Float(i - j) / Float(look)
                                let v: Float = want + (1 - want) * f
                                if v < g[j] { g[j] = v }
                            }
                        }
                    }
                }
            }
        }
        let release: Float = Float(exp(-1 / (releaseSeconds * Double(sampleRate))))
        var current: Float = 1
        need.withUnsafeBufferPointer { g in
            left.withUnsafeMutableBufferPointer { l in
                right.withUnsafeMutableBufferPointer { r in
                    for i in 0..<n {
                        let target: Float = g[i]
                        if target < current {
                            current = target
                        } else {
                            current = target + (current - target) * release
                        }
                        l[i] *= current
                        r[i] *= current
                    }
                }
            }
        }
    }

    /// 16-bit PCM little-endian WAV file.
    public func wav() -> Data {
        let n: Int = frames
        var data = Data()
        data.reserveCapacity(44 + n * 4)
        func u32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { data.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8))
        u32(UInt32(36 + n * 4))
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        u32(16)
        u16(1)
        u16(2)
        u32(UInt32(sampleRate))
        u32(UInt32(sampleRate * 4))
        u16(4)
        u16(16)
        data.append(contentsOf: Array("data".utf8))
        u32(UInt32(n * 4))
        var bytes = [UInt8](repeating: 0, count: n * 4)
        left.withUnsafeBufferPointer { l in
            right.withUnsafeBufferPointer { r in
                bytes.withUnsafeMutableBufferPointer { out in
                    for i in 0..<n {
                        let a: Int16 = AudioBuffer.pcm16(l[i])
                        let b: Int16 = AudioBuffer.pcm16(r[i])
                        let ua: UInt16 = UInt16(bitPattern: a)
                        let ub: UInt16 = UInt16(bitPattern: b)
                        out[i * 4] = UInt8(ua & 0xFF)
                        out[i * 4 + 1] = UInt8(ua >> 8)
                        out[i * 4 + 2] = UInt8(ub & 0xFF)
                        out[i * 4 + 3] = UInt8(ub >> 8)
                    }
                }
            }
        }
        data.append(contentsOf: bytes)
        return data
    }

    public static func pcm16(_ v: Float) -> Int16 {
        let c: Float = Swift.max(-1, Swift.min(1, v))
        return Int16((c * 32767).rounded())
    }

    /// Reads a 16-bit PCM WAV (mono or stereo).
    public static func fromWAV(_ data: Data) -> AudioBuffer? {
        let bytes = [UInt8](data)
        guard bytes.count >= 44, String(decoding: bytes[0..<4], as: UTF8.self) == "RIFF",
              String(decoding: bytes[8..<12], as: UTF8.self) == "WAVE" else { return nil }
        func le16(_ i: Int) -> Int { Int(bytes[i]) | Int(bytes[i + 1]) << 8 }
        func le32(_ i: Int) -> Int { le16(i) | le16(i + 2) << 16 }
        var pos: Int = 12
        var channels: Int = 0
        var rate: Int = 0
        var bits: Int = 0
        while pos + 8 <= bytes.count {
            let id: String = String(decoding: bytes[pos..<(pos + 4)], as: UTF8.self)
            let size: Int = le32(pos + 4)
            let body: Int = pos + 8
            if id == "fmt " && body + 16 <= bytes.count {
                channels = le16(body + 2)
                rate = le32(body + 4)
                bits = le16(body + 14)
            } else if id == "data" {
                guard bits == 16, channels == 1 || channels == 2, rate > 0 else { return nil }
                let end: Int = Swift.min(bytes.count, body + size)
                let count: Int = (end - body) / (2 * channels)
                var out = AudioBuffer(sampleRate: rate, frames: count)
                for i in 0..<count {
                    let a: Int = body + i * 2 * channels
                    let l: Float = Float(Int16(bitPattern: UInt16(le16(a)))) / 32768
                    let r: Float = channels == 2 ? Float(Int16(bitPattern: UInt16(le16(a + 2)))) / 32768 : l
                    out.left[i] = l
                    out.right[i] = r
                }
                return out
            }
            pos = body + size + (size % 2)
        }
        return nil
    }
}

// MARK: - DSP building blocks

/// Fast white noise (xorshift), −1…1.
public struct NoiseSource {
    public var state: UInt32

    public init(_ seed: UInt64) {
        let mixed: UInt64 = (seed ^ 0x9E37_79B9_7F4A_7C15) &* 0xBF58_476D_1CE4_E5B9
        state = UInt32(truncatingIfNeeded: mixed >> 17) | 1
    }

    @inline(__always) public mutating func next() -> Float {
        state ^= state << 13
        state ^= state >> 17
        state ^= state << 5
        return Float(Int32(bitPattern: state)) * (1.0 / 2_147_483_648.0)
    }

    /// 0…1.
    @inline(__always) public mutating func unit() -> Float { next() * 0.5 + 0.5 }
}

/// One-pole low-pass (and high-pass as input minus low-pass).
public struct OnePole {
    public var z: Float = 0
    public var a: Float

    public init(cutoff: Double, sampleRate: Int) {
        a = OnePole.coefficient(cutoff, sampleRate)
    }

    public static func coefficient(_ cutoff: Double, _ sampleRate: Int) -> Float {
        let c: Double = cutoff.clamped(1, Double(sampleRate) * 0.45)
        return Float(1 - exp(-2 * Double.pi * c / Double(sampleRate)))
    }

    public mutating func set(cutoff: Double, sampleRate: Int) { a = OnePole.coefficient(cutoff, sampleRate) }

    @inline(__always) public mutating func low(_ x: Float) -> Float {
        z += a * (x - z)
        return z
    }

    @inline(__always) public mutating func high(_ x: Float) -> Float {
        z += a * (x - z)
        return x - z
    }
}

/// State-variable filter (trapezoidal), cutoff can move between samples.
public struct StateFilter {
    public var ic1: Float = 0
    public var ic2: Float = 0
    public var a1: Float = 0
    public var a2: Float = 0
    public var a3: Float = 0
    public var k: Float = 1

    public init(cutoff: Double, q: Double, sampleRate: Int) {
        set(cutoff: cutoff, q: q, sampleRate: sampleRate)
    }

    public mutating func set(cutoff: Double, q: Double, sampleRate: Int) {
        let f: Double = cutoff.clamped(10, Double(sampleRate) * 0.45)
        let g: Double = tan(Double.pi * f / Double(sampleRate))
        let kk: Double = 1 / Swift.max(q, 0.05)
        let b1: Double = 1 / (1 + g * (g + kk))
        a1 = Float(b1)
        a2 = Float(g * b1)
        a3 = Float(g * g * b1)
        k = Float(kk)
    }

    /// (low, band, high)
    @inline(__always) public mutating func process(_ x: Float) -> (Float, Float, Float) {
        let v3: Float = x - ic2
        let v1: Float = a1 * ic1 + a2 * v3
        let v2: Float = ic2 + a2 * ic1 + a3 * v3
        ic1 = 2 * v1 - ic1
        ic2 = 2 * v2 - ic2
        return (v2, v1, x - k * v1 - v2)
    }

    @inline(__always) public mutating func low(_ x: Float) -> Float { process(x).0 }
    @inline(__always) public mutating func band(_ x: Float) -> Float { process(x).1 }
    @inline(__always) public mutating func high(_ x: Float) -> Float { process(x).2 }
}

public enum DSP {
    public static func midiToHz(_ note: Double) -> Double { 440 * pow(2, (note - 69) / 12) }

    /// Band-limiting correction for saw and pulse waves.
    @inline(__always) public static func polyBLEP(_ t: Float, _ dt: Float) -> Float {
        if t < dt {
            let x: Float = t / dt
            return x + x - x * x - 1
        }
        if t > 1 - dt {
            let x: Float = (t - 1) / dt
            return x * x + x + x + 1
        }
        return 0
    }

    @inline(__always) public static func saw(_ phase: Float, _ dt: Float) -> Float {
        2 * phase - 1 - polyBLEP(phase, dt)
    }

    @inline(__always) public static func pulse(_ phase: Float, _ dt: Float, duty: Float) -> Float {
        var v: Float = phase < duty ? 1 : -1
        v += polyBLEP(phase, dt)
        var shifted: Float = phase + 1 - duty
        if shifted >= 1 { shifted -= 1 }
        v -= polyBLEP(shifted, dt)
        return v
    }

    @inline(__always) public static func triangle(_ phase: Float) -> Float {
        phase < 0.5 ? 4 * phase - 1 : 3 - 4 * phase
    }

    /// Soft saturation without tanh: x / (1 + |x|), scaled so small signals pass at unity.
    @inline(__always) public static func soft(_ x: Float) -> Float { x / (1 + Swift.abs(x)) }

    /// A sine table for cheap oscillators.
    public static let sineTable: [Float] = {
        var t = [Float](repeating: 0, count: 4097)
        for i in 0...4096 { t[i] = Float(sin(Double(i) / 4096 * 2 * Double.pi)) }
        return t
    }()

    /// sin(2π·phase) for phase in 0..<1 from the table (linear interpolation).
    @inline(__always) public static func sine(_ phase: Float, _ table: UnsafeBufferPointer<Float>) -> Float {
        var p: Float = phase - Float(Int(phase))
        if p < 0 { p += 1 }
        let x: Float = p * 4096
        let i: Int = Int(x)
        let f: Float = x - Float(i)
        let a: Float = table[i]
        let b: Float = table[i + 1]
        return a + (b - a) * f
    }
}

/// A small stereo reverb (four combs and two all-passes per side), for the music and effects.
public struct Reverb {
    public let sampleRate: Int
    public var roomSize: Float
    public var damping: Float

    public init(sampleRate: Int, roomSize: Double = 0.78, damping: Double = 0.35) {
        self.sampleRate = sampleRate
        self.roomSize = Float(roomSize)
        self.damping = Float(damping)
    }

    /// Returns only the wet signal of `input`, plus a tail of `tail` seconds.
    public func process(_ input: AudioBuffer, tail: Double = 1.5) -> AudioBuffer {
        let scale: Double = Double(sampleRate) / 44100
        let combL: [Int] = [1116, 1188, 1277, 1356].map { Int(Double($0) * scale) }
        let allL: [Int] = [556, 441].map { Int(Double($0) * scale) }
        let spread: Int = Int(23 * scale)
        var out = AudioBuffer(sampleRate: sampleRate, frames: input.frames + Int(tail * Double(sampleRate)))
        out.left = Reverb.channel(input.left, total: out.frames, combs: combL, alls: allL, feedback: roomSize, damp: damping)
        out.right = Reverb.channel(input.right, total: out.frames, combs: combL.map { $0 + spread }, alls: allL.map { $0 + spread },
                                   feedback: roomSize, damp: damping)
        return out
    }

    private static func channel(_ x: [Float], total: Int, combs: [Int], alls: [Int], feedback: Float, damp: Float) -> [Float] {
        var out = [Float](repeating: 0, count: total)
        let n: Int = x.count
        // Comb bank.
        for length in combs {
            var buf = [Float](repeating: 0, count: Swift.max(length, 1))
            var idx: Int = 0
            var store: Float = 0
            buf.withUnsafeMutableBufferPointer { b in
                out.withUnsafeMutableBufferPointer { o in
                    x.withUnsafeBufferPointer { inp in
                        for i in 0..<total {
                            let input: Float = i < n ? inp[i] * 0.015 : 0
                            let y: Float = b[idx]
                            store = y * (1 - damp) + store * damp
                            b[idx] = input + store * feedback
                            idx += 1
                            if idx >= b.count { idx = 0 }
                            o[i] += y
                        }
                    }
                }
            }
        }
        // All-pass diffusion.
        for length in alls {
            var buf = [Float](repeating: 0, count: Swift.max(length, 1))
            var idx: Int = 0
            buf.withUnsafeMutableBufferPointer { b in
                out.withUnsafeMutableBufferPointer { o in
                    for i in 0..<total {
                        let input: Float = o[i]
                        let bv: Float = b[idx]
                        o[i] = bv - input
                        b[idx] = input + bv * 0.5
                        idx += 1
                        if idx >= b.count { idx = 0 }
                    }
                }
            }
        }
        return out
    }
}
