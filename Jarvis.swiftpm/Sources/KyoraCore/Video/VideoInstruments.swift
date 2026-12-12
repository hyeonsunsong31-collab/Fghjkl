import Foundation

/// Every instrument the soundtrack can play, each synthesised from scratch
/// (oscillators, plucked strings, FM, additive partials, filtered noise).
public enum Instrument: String, CaseIterable, Codable {
    // Chiptune.
    case pulseLead, pulseHarmony, triangleBass, chipKick, chipSnare, chipHat
    // Orchestra.
    case strings, brass, flute, harp, pizzicato, timpani, choir, horn
    // Keys and mallets.
    case piano, epiano, organ, bell, celesta, marimba, xylophone, glockenspiel
    // Band.
    case guitar, distGuitar, uprightBass, synthBass, bassoon
    // Synths.
    case supersaw, pluckSynth, pad
    // Drums and percussion.
    case kick, snare, hatClosed, hatOpen, ride, crash, clap, tom, taiko, woodblock, shaker, brush, rim

    public var isDrum: Bool {
        switch self {
        case .chipKick, .chipSnare, .chipHat, .kick, .snare, .hatClosed, .hatOpen, .ride, .crash, .clap, .tom, .taiko, .woodblock, .shaker, .brush, .rim:
            return true
        default:
            return false
        }
    }

    /// Seconds a note keeps sounding after it is released.
    public var release: Double {
        switch self {
        case .strings, .choir, .pad, .supersaw: return 0.5
        case .harp, .bell, .celesta, .glockenspiel, .piano, .epiano: return 0.6
        case .guitar, .uprightBass, .marimba, .xylophone, .timpani: return 0.4
        case .brass, .horn, .flute, .organ: return 0.18
        case .crash: return 2.2
        case .ride: return 1.2
        case .hatOpen, .taiko: return 0.6
        default: return 0.12
        }
    }

    /// Loudness trim so instruments sit together at the same velocity.
    public var level: Double {
        switch self {
        case .pulseLead, .pulseHarmony: return 0.2
        case .triangleBass: return 0.42
        case .chipKick: return 0.55
        case .chipSnare, .chipHat: return 0.3
        case .strings: return 0.28
        case .brass, .horn: return 0.3
        case .flute: return 0.42
        case .harp, .pizzicato, .guitar: return 0.5
        case .timpani: return 0.6
        case .choir: return 0.3
        case .piano: return 0.5
        case .epiano: return 0.45
        case .organ: return 0.22
        case .bell, .celesta, .glockenspiel: return 0.32
        case .marimba, .xylophone: return 0.45
        case .distGuitar: return 0.22
        case .uprightBass: return 0.6
        case .synthBass: return 0.3
        case .bassoon: return 0.32
        case .supersaw: return 0.14
        case .pluckSynth: return 0.25
        case .pad: return 0.3
        case .kick: return 0.85
        case .snare: return 0.55
        case .hatClosed, .hatOpen: return 0.25
        case .ride, .crash: return 0.22
        case .clap: return 0.45
        case .tom: return 0.6
        case .taiko: return 0.85
        case .woodblock: return 0.35
        case .shaker, .brush: return 0.18
        case .rim: return 0.35
        }
    }
}

/// Renders single notes of the instruments as mono samples (note length plus release).
public enum InstrumentSynth {
    public static func render(_ inst: Instrument, pitch: Double, duration: Double, velocity: Double, sampleRate: Int, seed: UInt64) -> [Float] {
        let sr: Double = Double(sampleRate)
        let held: Double = Swift.max(duration, 0.01)
        let total: Int = Swift.max(1, Int((held + inst.release) * sr))
        var out = [Float](repeating: 0, count: total)
        let f: Double = DSP.midiToHz(pitch)
        let v: Double = velocity.clamped(0.05, 1)
        let amp: Float = Float(inst.level * (0.35 + 0.65 * v))
        out.withUnsafeMutableBufferPointer { buf in
            DSP.sineTable.withUnsafeBufferPointer { table in
                let ctx = NoteContext(buf: buf, table: table, sr: sr, f: f, held: held, velocity: v, amp: amp, seed: seed, release: inst.release)
                switch inst {
                case .pulseLead: pulse(ctx, duty: 0.25, vibrato: true)
                case .pulseHarmony: pulse(ctx, duty: 0.125, vibrato: false)
                case .triangleBass: chipTriangle(ctx)
                case .chipKick: chipKick(ctx)
                case .chipSnare: chipNoise(ctx, decay: 0.12, hold: 2, tone: 190)
                case .chipHat: chipNoise(ctx, decay: 0.03, hold: 1, tone: 0)
                case .strings: ensemble(ctx, voices: 3, detune: 0.004, attack: 0.22, brightness: 6, vibratoDepth: 0.0045)
                case .choir: choir(ctx)
                case .brass: brass(ctx, bright: 1.0)
                case .horn: brass(ctx, bright: 0.55)
                case .flute: flute(ctx)
                case .harp: plucked(ctx, decay: 0.9965, brightness: 0.55, body: false)
                case .pizzicato: plucked(ctx, decay: 0.985, brightness: 0.45, body: true)
                case .guitar: plucked(ctx, decay: 0.9975, brightness: 0.8, body: true)
                case .timpani: timpani(ctx)
                case .piano: piano(ctx)
                case .epiano: electricPiano(ctx)
                case .organ: organ(ctx)
                case .bell: fmBell(ctx, ratio: 3.5, index: 3.2, tau: 1.6)
                case .celesta: fmBell(ctx, ratio: 4.0, index: 1.3, tau: 0.7)
                case .glockenspiel: mallet(ctx, partials: [1, 2.76, 5.4], gains: [1, 0.35, 0.15], tau: 0.9, overtoneTau: 0.12)
                case .marimba: mallet(ctx, partials: [1, 3.93, 9.2], gains: [1, 0.3, 0.06], tau: 0.38, overtoneTau: 0.05)
                case .xylophone: mallet(ctx, partials: [1, 3.0, 6.1], gains: [1, 0.4, 0.12], tau: 0.2, overtoneTau: 0.04)
                case .distGuitar: distortedGuitar(ctx)
                case .uprightBass: upright(ctx)
                case .synthBass: synthBass(ctx)
                case .bassoon: reed(ctx)
                case .supersaw: ensemble(ctx, voices: 5, detune: 0.009, attack: 0.08, brightness: 5, vibratoDepth: 0)
                case .pluckSynth: pluckSynth(ctx)
                case .pad: warmPad(ctx)
                case .kick: kick(ctx)
                case .snare: snare(ctx)
                case .hatClosed: hat(ctx, tau: 0.028)
                case .hatOpen: hat(ctx, tau: 0.2)
                case .ride: cymbal(ctx, tau: 0.7, ping: true)
                case .crash: cymbal(ctx, tau: 1.1, ping: false)
                case .clap: clap(ctx)
                case .tom: tom(ctx)
                case .taiko: taiko(ctx)
                case .woodblock: woodblock(ctx)
                case .shaker: shaker(ctx, tau: 0.05, cutoff: 6500)
                case .brush: shaker(ctx, tau: 0.14, cutoff: 3500)
                case .rim: rim(ctx)
                }
            }
        }
        return out
    }

    public struct NoteContext {
        public let buf: UnsafeMutableBufferPointer<Float>
        public let table: UnsafeBufferPointer<Float>
        public let sr: Double
        public let f: Double
        public let held: Double
        public let velocity: Double
        public let amp: Float
        public let seed: UInt64
        public let release: Double

        public var count: Int { buf.count }
        public var heldSamples: Int { Int(held * sr) }
        public var dt: Float { Float(f / sr) }

        /// Attack–decay–sustain–release level at sample `i` (linear attack, exponential decay and release).
        public func adsr(_ i: Int, attack: Double, decay: Double, sustain: Double) -> Float {
            let t: Double = Double(i) / sr
            var level: Double
            if t < attack {
                level = t / Swift.max(attack, 1e-4)
            } else {
                level = sustain + (1 - sustain) * exp(-(t - attack) / Swift.max(decay, 1e-4))
            }
            if t > held {
                let r: Double = Swift.max(release * 0.35, 0.01)
                let atOff: Double = held < attack ? held / Swift.max(attack, 1e-4) : sustain + (1 - sustain) * exp(-(held - attack) / Swift.max(decay, 1e-4))
                level = atOff * exp(-(t - held) / r)
            }
            return Float(level)
        }

        public init(buf: UnsafeMutableBufferPointer<Float>, table: UnsafeBufferPointer<Float>, sr: Double, f: Double, held: Double, velocity: Double, amp: Float, seed: UInt64, release: Double) {
            self.buf = buf
            self.table = table
            self.sr = sr
            self.f = f
            self.held = held
            self.velocity = velocity
            self.amp = amp
            self.seed = seed
            self.release = release
        }
    }

    /// Fills `env` with an ADSR curve computed in blocks (cheaper than per-sample exp).
    public static func envelope(_ c: NoteContext, attack: Double, decay: Double, sustain: Double) -> [Float] {
        let n: Int = c.count
        var env = [Float](repeating: 0, count: n)
        let block: Int = 32
        var i: Int = 0
        while i < n {
            let a: Float = c.adsr(i, attack: attack, decay: decay, sustain: sustain)
            let j: Int = Swift.min(i + block, n)
            let b: Float = c.adsr(j, attack: attack, decay: decay, sustain: sustain)
            for k in i..<j {
                let fr: Float = Float(k - i) / Float(block)
                env[k] = a + (b - a) * fr
            }
            i = j
        }
        return env
    }

    // MARK: Chiptune

    public static func pulse(_ c: NoteContext, duty: Float, vibrato: Bool) {
        let env: [Float] = envelope(c, attack: 0.004, decay: 0.09, sustain: 0.7)
        var phase: Float = 0
        let base: Double = c.f / c.sr
        for i in 0..<c.count {
            var inc: Float = Float(base)
            if vibrato {
                let t: Double = Double(i) / c.sr
                if t > 0.18 {
                    let depth: Double = Swift.min((t - 0.18) * 0.6, 0.006)
                    inc = Float(base * (1 + depth * sin(t * 2 * Double.pi * 5.5)))
                }
            }
            phase += inc
            if phase >= 1 { phase -= 1 }
            // Volume in 16 steps, like an old sound chip.
            let stepped: Float = (env[i] * 15).rounded() / 15
            c.buf[i] = DSP.pulse(phase, inc, duty: duty) * stepped * c.amp
        }
    }

    public static func chipTriangle(_ c: NoteContext) {
        let inc: Float = c.dt
        var phase: Float = 0
        let off: Int = c.heldSamples
        let fadeN: Int = Swift.max(1, Int(0.02 * c.sr))
        for i in 0..<c.count {
            phase += inc
            if phase >= 1 { phase -= 1 }
            let tri: Float = (DSP.triangle(phase) * 7.5).rounded() / 7.5
            var g: Float = 1
            if i > off { g = Swift.max(0, 1 - Float(i - off) / Float(fadeN)) }
            if i < 40 { g *= Float(i) / 40 }
            c.buf[i] = tri * g * c.amp
        }
    }

    public static func chipKick(_ c: NoteContext) {
        var phase: Float = 0
        var noise = NoiseSource(c.seed)
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            let freq: Double = 50 + 170 * exp(-t / 0.025)
            phase += Float(freq / c.sr)
            if phase >= 1 { phase -= 1 }
            let sq: Float = phase < 0.5 ? 1 : -1
            let env: Float = Float(exp(-t / 0.09))
            let click: Float = t < 0.006 ? noise.next() * 0.6 : 0
            c.buf[i] = (sq * env + click) * c.amp
        }
    }

    public static func chipNoise(_ c: NoteContext, decay: Double, hold: Int, tone: Double) {
        var noise = NoiseSource(c.seed)
        var held: Float = 0
        var phase: Float = 0
        for i in 0..<c.count {
            if i % Swift.max(hold, 1) == 0 { held = noise.next() }
            let t: Double = Double(i) / c.sr
            let env: Float = Float(exp(-t / decay))
            var v: Float = held * env
            if tone > 0 {
                phase += Float(tone / c.sr)
                if phase >= 1 { phase -= 1 }
                v += DSP.triangle(phase) * Float(exp(-t / 0.03)) * 0.6
            }
            c.buf[i] = v * c.amp
        }
    }

    // MARK: Orchestra

    /// Detuned saws through a low-pass: strings and big synth pads.
    public static func ensemble(_ c: NoteContext, voices: Int, detune: Double, attack: Double, brightness: Double, vibratoDepth: Double) {
        let env: [Float] = envelope(c, attack: attack, decay: 0.8, sustain: 0.85)
        var rng = VideoRandom(c.seed)
        var phases: [Float] = []
        var incs: [Double] = []
        for k in 0..<voices {
            phases.append(Float(rng.unit()))
            let spread: Double = voices > 1 ? (Double(k) / Double(voices - 1) - 0.5) * 2 : 0
            incs.append(c.f * (1 + spread * detune) / c.sr)
        }
        let cutoff: Double = Swift.min(c.f * brightness * (0.6 + 0.6 * c.velocity), 7000)
        var filter = StateFilter(cutoff: cutoff, q: 0.75, sampleRate: Int(c.sr))
        var filter2 = OnePole(cutoff: cutoff * 1.5, sampleRate: Int(c.sr))
        let norm: Float = 1 / Float(voices).squareRoot()
        for i in 0..<c.count {
            var vib: Double = 1
            if vibratoDepth > 0 {
                let t: Double = Double(i) / c.sr
                if t > 0.25 {
                    vib = 1 + vibratoDepth * Swift.min((t - 0.25) * 2, 1) * sin(t * 2 * Double.pi * 5.2)
                }
            }
            var s: Float = 0
            for k in 0..<voices {
                let inc: Float = Float(incs[k] * vib)
                var p: Float = phases[k] + inc
                if p >= 1 { p -= 1 }
                phases[k] = p
                s += DSP.saw(p, inc)
            }
            let y: Float = filter2.low(filter.low(s * norm))
            c.buf[i] = y * env[i] * c.amp
        }
    }

    public static func choir(_ c: NoteContext) {
        let env: [Float] = envelope(c, attack: 0.35, decay: 1.0, sustain: 0.9)
        var phases: [Float] = [0, 0.33, 0.66]
        let detune: [Double] = [-0.003, 0, 0.0035]
        // Formants of an open "ah".
        var f1 = StateFilter(cutoff: 750, q: 6, sampleRate: Int(c.sr))
        var f2 = StateFilter(cutoff: 1150, q: 7, sampleRate: Int(c.sr))
        var f3 = StateFilter(cutoff: 2600, q: 8, sampleRate: Int(c.sr))
        var noise = NoiseSource(c.seed)
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            let vib: Double = 1 + 0.004 * sin(t * 2 * Double.pi * 5.0)
            var s: Float = 0
            for k in 0..<3 {
                let inc: Float = Float(c.f * (1 + detune[k]) * vib / c.sr)
                var p: Float = phases[k] + inc
                if p >= 1 { p -= 1 }
                phases[k] = p
                s += DSP.saw(p, inc)
            }
            s += noise.next() * 0.08
            let y: Float = f1.band(s) * 1.0 + f2.band(s) * 0.7 + f3.band(s) * 0.25
            c.buf[i] = y * env[i] * c.amp * 0.75
        }
    }

    public static func brass(_ c: NoteContext, bright: Double) {
        let env: [Float] = envelope(c, attack: 0.045, decay: 0.3, sustain: 0.8)
        var p1: Float = 0
        var p2: Float = 0.5
        var filter = StateFilter(cutoff: c.f * 2, q: 1.1, sampleRate: Int(c.sr))
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            // A slight scoop up into the note.
            let scoop: Double = 1 - 0.012 * exp(-t / 0.04)
            let inc1: Float = Float(c.f * scoop / c.sr)
            let inc2: Float = Float(c.f * scoop * 1.003 / c.sr)
            p1 += inc1
            if p1 >= 1 { p1 -= 1 }
            p2 += inc2
            if p2 >= 1 { p2 -= 1 }
            if i % 32 == 0 {
                let open: Double = 1.5 + (6.5 * bright) * (1 - exp(-t / 0.06)) * (0.6 + 0.4 * c.velocity) - 2.5 * bright * (1 - exp(-t / 0.4))
                filter.set(cutoff: Swift.min(c.f * Swift.max(open, 1.2), 9000), q: 1.1, sampleRate: Int(c.sr))
            }
            let s: Float = (DSP.saw(p1, inc1) + DSP.saw(p2, inc2)) * 0.5
            c.buf[i] = DSP.soft(filter.low(s) * 1.6) * env[i] * c.amp
        }
    }

    public static func flute(_ c: NoteContext) {
        let env: [Float] = envelope(c, attack: 0.06, decay: 0.5, sustain: 0.85)
        var phase: Float = 0
        var noise = NoiseSource(c.seed)
        var breath = StateFilter(cutoff: Swift.min(c.f * 2, 8000), q: 2, sampleRate: Int(c.sr))
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            var vib: Double = 1
            if t > 0.2 { vib = 1 + 0.005 * Swift.min((t - 0.2) * 3, 1) * sin(t * 2 * Double.pi * 5.0) }
            phase += Float(c.f * vib / c.sr)
            if phase >= 1 { phase -= 1 }
            let s: Float = DSP.sine(phase, c.table) + 0.12 * DSP.sine(phase * 2, c.table) + 0.04 * DSP.sine(phase * 3, c.table)
            let air: Float = breath.band(noise.next()) * 0.35
            c.buf[i] = (s + air) * env[i] * c.amp
        }
    }

    /// Karplus–Strong string: harp, pizzicato, guitar.
    public static func plucked(_ c: NoteContext, decay: Float, brightness: Double, body: Bool) {
        let period: Double = c.sr / c.f
        let n: Int = Swift.max(2, Int(period - 0.5))
        var line = [Float](repeating: 0, count: n)
        var noise = NoiseSource(c.seed)
        var shape = OnePole(cutoff: 800 + 7000 * brightness * c.velocity, sampleRate: Int(c.sr))
        for k in 0..<n { line[k] = shape.low(noise.next()) }
        var idx: Int = 0
        var last: Float = 0
        let off: Int = c.heldSamples
        var bodyFilter = StateFilter(cutoff: 220, q: 1.4, sampleRate: Int(c.sr))
        // A higher note decays faster per sample; keep the ring time similar across the range.
        let perSample: Float = powf(decay, Float(220 / Swift.max(c.f, 30)))
        let loss: Float = Swift.min(Swift.max(perSample, 0.95), 0.99995)
        for i in 0..<c.count {
            let cur: Float = line[idx]
            var y: Float = (cur + last) * 0.5 * loss
            if i > off { y *= 0.996 }
            last = cur
            line[idx] = y
            idx += 1
            if idx >= n { idx = 0 }
            var s: Float = cur
            if body { s += bodyFilter.band(cur) * 0.4 }
            c.buf[i] = s * c.amp
        }
    }

    public static func timpani(_ c: NoteContext) {
        var phases: [Float] = [0, 0, 0]
        let ratios: [Double] = [1, 1.5, 1.98]
        let gains: [Float] = [1, 0.5, 0.25]
        let taus: [Double] = [1.3, 0.6, 0.4]
        var noise = NoiseSource(c.seed)
        var mallet = OnePole(cutoff: 900, sampleRate: Int(c.sr))
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            var s: Float = 0
            for k in 0..<3 {
                phases[k] += Float(c.f * ratios[k] / c.sr)
                if phases[k] >= 1 { phases[k] -= 1 }
                s += DSP.sine(phases[k], c.table) * gains[k] * Float(exp(-t / taus[k]))
            }
            let hit: Float = t < 0.03 ? mallet.low(noise.next()) * Float(1 - t / 0.03) * 1.5 : 0
            c.buf[i] = (s + hit) * c.amp
        }
    }

    // MARK: Keys and mallets

    public static func piano(_ c: NoteContext) {
        let partials: Int = c.f > 1200 ? 3 : (c.f > 600 ? 5 : 7)
        let inharm: Double = 0.0002 + 0.0006 * ((c.f - 60) / 2000).clamped(0, 1)
        var phases = [Float](repeating: 0, count: partials)
        var incs: [Float] = []
        var gains: [Float] = []
        var decays: [Float] = []
        let baseTau: Double = 3.2 - 2.4 * ((c.f - 60) / 1500).clamped(0, 1)
        for k in 0..<partials {
            let n: Double = Double(k + 1)
            let fk: Double = c.f * n * (1 + inharm * n * n).squareRoot()
            incs.append(Float(fk / c.sr))
            let bright: Double = 0.6 + 0.8 * c.velocity
            gains.append(fk < c.sr * 0.45 ? Float(pow(n, -1.25) * pow(bright, n - 1) * 0.9) : 0)
            decays.append(Float(exp(-1 / (baseTau / (1 + 0.7 * (n - 1)) * c.sr))))
        }
        var levels = [Float](repeating: 1, count: partials)
        var detunedPhase: Float = 0.25
        let detunedInc: Float = Float(c.f * 1.0007 / c.sr)
        var noise = NoiseSource(c.seed)
        var hammer = OnePole(cutoff: 2500, sampleRate: Int(c.sr))
        let off: Int = c.heldSamples
        let damp: Float = Float(exp(-1 / (0.09 * c.sr)))
        var damper: Float = 1
        let attackN: Int = Swift.max(1, Int(0.002 * c.sr))
        for i in 0..<c.count {
            var s: Float = 0
            for k in 0..<partials {
                var p: Float = phases[k] + incs[k]
                if p >= 1 { p -= 1 }
                phases[k] = p
                s += DSP.sine(p, c.table) * gains[k] * levels[k]
                levels[k] *= decays[k]
            }
            detunedPhase += detunedInc
            if detunedPhase >= 1 { detunedPhase -= 1 }
            s += DSP.sine(detunedPhase, c.table) * gains[0] * levels[0] * 0.5
            if i < 220 { s += hammer.low(noise.next()) * Float(1 - Double(i) / 220) * 0.25 }
            if i > off { damper *= damp }
            let a: Float = i < attackN ? Float(i) / Float(attackN) : 1
            c.buf[i] = s * damper * a * c.amp * 0.8
        }
    }

    public static func electricPiano(_ c: NoteContext) {
        var pc: Float = 0
        var pm: Float = 0
        var pt: Float = 0
        let incC: Float = Float(c.f / c.sr)
        let incT: Float = Float(c.f * 14 / c.sr)
        let off: Int = c.heldSamples
        let damp: Float = Float(exp(-1 / (0.12 * c.sr)))
        var damper: Float = 1
        let tau: Double = 1.6 - 0.9 * ((c.f - 100) / 1200).clamped(0, 1)
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            let index: Float = Float((0.4 + 2.2 * c.velocity) * exp(-t / 0.35) + 0.25)
            pm += incC
            if pm >= 1 { pm -= 1 }
            pt += incT
            if pt >= 1 { pt -= 1 }
            let mod: Float = DSP.sine(pm, c.table) * index * 0.16
            let tine: Float = DSP.sine(pt, c.table) * Float(exp(-t / 0.02)) * 0.15
            pc += incC
            if pc >= 1 { pc -= 1 }
            let s: Float = DSP.sine(pc + mod, c.table) + tine
            if i > off { damper *= damp }
            let env: Float = Float(exp(-t / tau)) * (i < 60 ? Float(i) / 60 : 1)
            let trem: Float = Float(1 + 0.08 * sin(t * 2 * Double.pi * 4.5))
            c.buf[i] = s * env * damper * trem * c.amp
        }
    }

    public static func organ(_ c: NoteContext) {
        let env: [Float] = envelope(c, attack: 0.012, decay: 0.2, sustain: 1)
        var phase: Float = 0
        let gains: [Float] = [1, 0.55, 0.35, 0.22, 0.12]
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            phase += Float(c.f * (1 + 0.002 * sin(t * 2 * Double.pi * 6.5)) / c.sr)
            if phase >= 1 { phase -= 1 }
            var s: Float = 0
            for k in 0..<5 { s += DSP.sine(phase * Float(k + 1), c.table) * gains[k] }
            c.buf[i] = s * env[i] * c.amp
        }
    }

    public static func fmBell(_ c: NoteContext, ratio: Double, index: Double, tau: Double) {
        var pc: Float = 0
        var pm: Float = 0
        let incC: Float = Float(c.f / c.sr)
        let incM: Float = Float(c.f * ratio / c.sr)
        let off: Int = c.heldSamples
        let damp: Float = Float(exp(-1 / (0.3 * c.sr)))
        var damper: Float = 1
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            pm += incM
            if pm >= 1 { pm -= 1 }
            let idx: Float = Float(index * exp(-t / (tau * 0.4)) * (0.5 + 0.5 * c.velocity))
            let mod: Float = DSP.sine(pm, c.table) * idx * 0.16
            pc += incC
            if pc >= 1 { pc -= 1 }
            if i > off { damper *= damp }
            let env: Float = Float(exp(-t / tau)) * (i < 30 ? Float(i) / 30 : 1)
            c.buf[i] = DSP.sine(pc + mod, c.table) * env * damper * c.amp
        }
    }

    public static func mallet(_ c: NoteContext, partials: [Double], gains: [Float], tau: Double, overtoneTau: Double) {
        var phases = [Float](repeating: 0, count: partials.count)
        var incs: [Float] = []
        for r in partials { incs.append(Float(Swift.min(c.f * r, c.sr * 0.45) / c.sr)) }
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            var s: Float = 0
            for k in 0..<partials.count {
                var p: Float = phases[k] + incs[k]
                if p >= 1 { p -= 1 }
                phases[k] = p
                let d: Double = k == 0 ? tau : overtoneTau
                s += DSP.sine(p, c.table) * gains[k] * Float(exp(-t / d))
            }
            let a: Float = i < 25 ? Float(i) / 25 : 1
            c.buf[i] = s * a * c.amp
        }
    }

    // MARK: Band

    public static func distortedGuitar(_ c: NoteContext) {
        let palm: Bool = c.held < 0.2
        let env: [Float] = envelope(c, attack: 0.003, decay: palm ? 0.08 : 0.9, sustain: palm ? 0.2 : 0.7)
        var p1: Float = 0
        var p2: Float = 0.3
        var p3: Float = 0.6
        var tone = StateFilter(cutoff: palm ? 1400 : 3200, q: 0.9, sampleRate: Int(c.sr))
        var post = OnePole(cutoff: 5000, sampleRate: Int(c.sr))
        let i1: Float = Float(c.f / c.sr)
        let i2: Float = Float(c.f * 1.004 / c.sr)
        let i3: Float = Float(c.f * 0.5 / c.sr)
        for i in 0..<c.count {
            p1 += i1
            if p1 >= 1 { p1 -= 1 }
            p2 += i2
            if p2 >= 1 { p2 -= 1 }
            p3 += i3
            if p3 >= 1 { p3 -= 1 }
            let s: Float = DSP.saw(p1, i1) + DSP.saw(p2, i2) + 0.5 * DSP.saw(p3, i3)
            let driven: Float = DSP.soft(s * 4) * 1.3
            c.buf[i] = post.low(tone.low(driven)) * env[i] * c.amp
        }
    }

    public static func upright(_ c: NoteContext) {
        var phase: Float = 0
        let inc: Float = Float(c.f / c.sr)
        var noise = NoiseSource(c.seed)
        var thump = OnePole(cutoff: 400, sampleRate: Int(c.sr))
        let off: Int = c.heldSamples
        let damp: Float = Float(exp(-1 / (0.06 * c.sr)))
        var damper: Float = 1
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            phase += inc
            if phase >= 1 { phase -= 1 }
            let s: Float = DSP.sine(phase, c.table) + 0.45 * DSP.sine(phase * 2, c.table) * Float(exp(-t / 0.25)) + 0.15 * DSP.sine(phase * 3, c.table) * Float(exp(-t / 0.12))
            let pluck: Float = t < 0.02 ? thump.low(noise.next()) * Float(1 - t / 0.02) : 0
            if i > off { damper *= damp }
            let env: Float = Float(exp(-t / 0.9)) * (i < 80 ? Float(i) / 80 : 1)
            c.buf[i] = (s * env + pluck) * damper * c.amp
        }
    }

    public static func synthBass(_ c: NoteContext) {
        let env: [Float] = envelope(c, attack: 0.003, decay: 0.25, sustain: 0.75)
        var p1: Float = 0
        var p2: Float = 0
        let i1: Float = Float(c.f / c.sr)
        let i2: Float = Float(c.f * 0.5 / c.sr)
        var filter = StateFilter(cutoff: c.f * 8, q: 1.6, sampleRate: Int(c.sr))
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            if i % 32 == 0 {
                let cut: Double = c.f * (1.8 + 7 * exp(-t / 0.12) * c.velocity)
                filter.set(cutoff: Swift.min(cut, 6000), q: 1.6, sampleRate: Int(c.sr))
            }
            p1 += i1
            if p1 >= 1 { p1 -= 1 }
            p2 += i2
            if p2 >= 1 { p2 -= 1 }
            let s: Float = DSP.saw(p1, i1) * 0.7 + DSP.pulse(p2, i2, duty: 0.5) * 0.5
            c.buf[i] = DSP.soft(filter.low(s) * 1.4) * env[i] * c.amp
        }
    }

    public static func reed(_ c: NoteContext) {
        let env: [Float] = envelope(c, attack: 0.025, decay: 0.3, sustain: 0.8)
        var phase: Float = 0
        var filter = StateFilter(cutoff: Swift.min(c.f * 5, 2200), q: 1.3, sampleRate: Int(c.sr))
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            let vib: Double = t > 0.15 ? 1 + 0.006 * sin(t * 2 * Double.pi * 5.5) : 1
            let inc: Float = Float(c.f * vib / c.sr)
            phase += inc
            if phase >= 1 { phase -= 1 }
            let s: Float = DSP.pulse(phase, inc, duty: 0.32)
            c.buf[i] = filter.low(s) * env[i] * c.amp
        }
    }

    // MARK: Synths

    public static func pluckSynth(_ c: NoteContext) {
        let env: [Float] = envelope(c, attack: 0.002, decay: 0.28, sustain: 0.25)
        var p1: Float = 0
        var p2: Float = 0.5
        let i1: Float = Float(c.f / c.sr)
        let i2: Float = Float(c.f * 1.006 / c.sr)
        var filter = StateFilter(cutoff: c.f * 10, q: 2.2, sampleRate: Int(c.sr))
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            if i % 32 == 0 {
                filter.set(cutoff: Swift.min(c.f * (1.5 + 12 * exp(-t / 0.07)), 9000), q: 2.2, sampleRate: Int(c.sr))
            }
            p1 += i1
            if p1 >= 1 { p1 -= 1 }
            p2 += i2
            if p2 >= 1 { p2 -= 1 }
            let s: Float = (DSP.saw(p1, i1) + DSP.pulse(p2, i2, duty: 0.4)) * 0.5
            c.buf[i] = filter.low(s) * env[i] * c.amp
        }
    }

    public static func warmPad(_ c: NoteContext) {
        let env: [Float] = envelope(c, attack: 0.6, decay: 1.5, sustain: 0.9)
        var p1: Float = 0
        var p2: Float = 0.37
        var p3: Float = 0
        var filter = OnePole(cutoff: Swift.min(c.f * 4, 2500), sampleRate: Int(c.sr))
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            let drift: Double = 1 + 0.002 * sin(t * 2 * Double.pi * 0.3)
            p1 += Float(c.f * drift / c.sr)
            if p1 >= 1 { p1 -= 1 }
            p2 += Float(c.f * 1.004 / c.sr)
            if p2 >= 1 { p2 -= 1 }
            p3 += Float(c.f * 0.5 / c.sr)
            if p3 >= 1 { p3 -= 1 }
            let s: Float = DSP.triangle(p1) + DSP.triangle(p2) + 0.6 * DSP.sine(p3, c.table)
            c.buf[i] = filter.low(s) * env[i] * c.amp * 0.6
        }
    }

    // MARK: Drums

    public static func kick(_ c: NoteContext) {
        var phase: Float = 0
        var noise = NoiseSource(c.seed)
        var clickFilter = OnePole(cutoff: 3000, sampleRate: Int(c.sr))
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            let freq: Double = 46 + 120 * exp(-t / 0.028)
            phase += Float(freq / c.sr)
            if phase >= 1 { phase -= 1 }
            let body: Float = DSP.sine(phase, c.table) * Float(exp(-t / 0.2))
            let click: Float = t < 0.004 ? clickFilter.high(noise.next()) * 0.5 : 0
            c.buf[i] = DSP.soft((body + click) * 1.5) * c.amp
        }
    }

    public static func snare(_ c: NoteContext) {
        var p1: Float = 0
        var p2: Float = 0
        var noise = NoiseSource(c.seed)
        var hp = StateFilter(cutoff: 1800, q: 0.7, sampleRate: Int(c.sr))
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            p1 += Float(185 / c.sr)
            if p1 >= 1 { p1 -= 1 }
            p2 += Float(330 / c.sr)
            if p2 >= 1 { p2 -= 1 }
            let tone: Float = (DSP.sine(p1, c.table) + 0.5 * DSP.sine(p2, c.table)) * Float(exp(-t / 0.045))
            let rattle: Float = hp.high(noise.next()) * Float(exp(-t / 0.11))
            c.buf[i] = (tone * 0.7 + rattle) * c.amp
        }
    }

    public static func hat(_ c: NoteContext, tau: Double) {
        var noise = NoiseSource(c.seed)
        let cutoff: Double = Swift.min(7000, c.sr * 0.28)
        var h1 = OnePole(cutoff: cutoff, sampleRate: Int(c.sr))
        var h2 = OnePole(cutoff: cutoff, sampleRate: Int(c.sr))
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            let v: Float = h2.high(h1.high(noise.next()))
            c.buf[i] = v * Float(exp(-t / tau)) * c.amp * 2.6
        }
    }

    /// Metallic noise from detuned square waves (the classic drum-machine cymbal).
    public static func cymbal(_ c: NoteContext, tau: Double, ping: Bool) {
        let freqs: [Double] = [205.3, 304.4, 369.6, 522.7, 540.0, 800.0]
        var phases = [Float](repeating: 0, count: freqs.count)
        var noise = NoiseSource(c.seed)
        var hp = StateFilter(cutoff: 5500, q: 0.8, sampleRate: Int(c.sr))
        var pingPhase: Float = 0
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            var s: Float = 0
            for k in 0..<freqs.count {
                phases[k] += Float(freqs[k] * 2.3 / c.sr)
                if phases[k] >= 1 { phases[k] -= 1 }
                s += phases[k] < 0.5 ? 1 : -1
            }
            s = s * 0.16 + noise.next() * 0.4
            var v: Float = hp.high(s) * Float(exp(-t / tau))
            if ping {
                pingPhase += Float(3150 / c.sr)
                if pingPhase >= 1 { pingPhase -= 1 }
                v += DSP.sine(pingPhase, c.table) * Float(exp(-t / 0.25)) * 0.25
            }
            let a: Float = i < 20 ? Float(i) / 20 : 1
            c.buf[i] = v * a * c.amp
        }
    }

    public static func clap(_ c: NoteContext) {
        var noise = NoiseSource(c.seed)
        var bp = StateFilter(cutoff: 1200, q: 1.2, sampleRate: Int(c.sr))
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            var env: Double = exp(-Swift.max(t - 0.02, 0) / 0.08)
            if t < 0.02 {
                let burst: Double = (t / 0.0067).truncatingRemainder(dividingBy: 1)
                env = exp(-burst * 4)
            }
            c.buf[i] = bp.band(noise.next()) * Float(env) * c.amp * 2.2
        }
    }

    public static func tom(_ c: NoteContext) {
        var phase: Float = 0
        var noise = NoiseSource(c.seed)
        let base: Double = c.f.clamped(70, 260)
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            let freq: Double = base * (1 + 0.5 * exp(-t / 0.04))
            phase += Float(freq / c.sr)
            if phase >= 1 { phase -= 1 }
            let s: Float = DSP.sine(phase, c.table) * Float(exp(-t / 0.28)) + noise.next() * Float(exp(-t / 0.01)) * 0.2
            c.buf[i] = s * c.amp
        }
    }

    public static func taiko(_ c: NoteContext) {
        var phase: Float = 0
        var noise = NoiseSource(c.seed)
        var low = OnePole(cutoff: 500, sampleRate: Int(c.sr))
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            let freq: Double = 58 + 45 * exp(-t / 0.05)
            phase += Float(freq / c.sr)
            if phase >= 1 { phase -= 1 }
            let body: Float = DSP.sine(phase, c.table) * Float(exp(-t / 0.55))
            let skin: Float = low.low(noise.next()) * Float(exp(-t / 0.06)) * 1.2
            c.buf[i] = DSP.soft((body + skin) * 1.4) * c.amp
        }
    }

    public static func woodblock(_ c: NoteContext) {
        var p1: Float = 0
        var p2: Float = 0
        let f1: Double = c.f.clamped(500, 1400)
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            p1 += Float(f1 / c.sr)
            if p1 >= 1 { p1 -= 1 }
            p2 += Float(f1 * 2.1 / c.sr)
            if p2 >= 1 { p2 -= 1 }
            c.buf[i] = (DSP.sine(p1, c.table) + 0.4 * DSP.sine(p2, c.table)) * Float(exp(-t / 0.035)) * c.amp
        }
    }

    public static func shaker(_ c: NoteContext, tau: Double, cutoff: Double) {
        var noise = NoiseSource(c.seed)
        var bp = StateFilter(cutoff: cutoff, q: 0.9, sampleRate: Int(c.sr))
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            let env: Double = t < 0.012 ? t / 0.012 : exp(-(t - 0.012) / tau)
            c.buf[i] = bp.band(noise.next()) * Float(env) * c.amp * 2
        }
    }

    public static func rim(_ c: NoteContext) {
        var phase: Float = 0
        var noise = NoiseSource(c.seed)
        var hp = OnePole(cutoff: 2000, sampleRate: Int(c.sr))
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            phase += Float(1650 / c.sr)
            if phase >= 1 { phase -= 1 }
            c.buf[i] = (DSP.sine(phase, c.table) * 0.6 + hp.high(noise.next()) * 0.5) * Float(exp(-t / 0.02)) * c.amp
        }
    }
}
