import Foundation

/// Sound effects, ambiences and creature voices, all synthesised (no samples, no downloads).
public enum SoundFX {
    public static let ambiences: Set<String> = ["rain", "waves", "water", "city", "underwater", "spacehum", "wind", "drips", "crickets", "birds", "rumble"]
    public static let voices: Set<String> = ["meow", "bark", "tweet", "growl", "beep"]
    public static let all: [String] = ["step", "boing", "squish", "whoosh", "whistle", "bang", "chime", "pop", "blip", "clash", "thud", "cheer",
                                "thunder", "rumble", "roar", "twinkle", "engine", "jet", "rotor", "rain", "waves", "water", "city",
                                "underwater", "spacehum", "wind", "drips", "crickets", "birds", "meow", "bark", "tweet", "growl", "beep"]

    public struct Context {
        public let buf: UnsafeMutableBufferPointer<Float>
        public let table: UnsafeBufferPointer<Float>
        public let sr: Double
        public let seed: UInt64
        public let duration: Double

        public var count: Int { buf.count }

        /// A smooth random value in 0…1 drifting at `rate` changes per second.
        public func drift(_ t: Double, rate: Double, salt: UInt64) -> Double {
            VideoNoise.value(t * rate, 0.5, seed: seed &+ salt)
        }

        public init(buf: UnsafeMutableBufferPointer<Float>, table: UnsafeBufferPointer<Float>, sr: Double, seed: UInt64, duration: Double) {
            self.buf = buf
            self.table = table
            self.sr = sr
            self.seed = seed
            self.duration = duration
        }
    }

    /// Mono samples for one effect. `surface` shapes footsteps (grass, snow, stone...).
    public static func render(_ kind: String, duration: Double, sampleRate: Int, seed: UInt64, surface: String = "") -> [Float] {
        let sr: Double = Double(sampleRate)
        let n: Int = Swift.max(1, Int(Swift.max(duration, 0.02) * sr))
        var out = [Float](repeating: 0, count: n)
        out.withUnsafeMutableBufferPointer { buf in
            DSP.sineTable.withUnsafeBufferPointer { table in
                let c = Context(buf: buf, table: table, sr: sr, seed: seed, duration: Swift.max(duration, 0.02))
                switch kind {
                case "step": step(c, surface: surface)
                case "boing": boing(c)
                case "squish": squish(c)
                case "whoosh": whoosh(c)
                case "whistle": whistle(c)
                case "bang": bang(c)
                case "chime": chime(c, sampleRate: sampleRate)
                case "pop": pop(c)
                case "blip": blip(c)
                case "clash": clash(c)
                case "thud": thud(c)
                case "cheer": cheer(c)
                case "thunder": thunder(c)
                case "rumble": rumble(c)
                case "roar": rocketRoar(c)
                case "twinkle": twinkle(c)
                case "engine": engine(c)
                case "jet": jet(c)
                case "rotor": rotor(c)
                case "rain": rain(c)
                case "waves": waves(c)
                case "water": water(c)
                case "city": city(c)
                case "underwater": underwater(c)
                case "spacehum": spaceHum(c)
                case "wind": wind(c)
                case "drips": drips(c)
                case "crickets": crickets(c)
                case "birds": birds(c)
                case "meow": meow(c)
                case "bark": bark(c)
                case "tweet": tweet(c, at: 0, pitch: 1)
                case "growl": growl(c)
                case "beep": beep(c)
                default: break
                }
            }
        }
        return out
    }

    /// Fade in and out (seconds) applied in place.
    public static func edges(_ c: Context, fadeIn: Double, fadeOut: Double) {
        let fi: Int = Swift.min(c.count, Int(fadeIn * c.sr))
        let fo: Int = Swift.min(c.count, Int(fadeOut * c.sr))
        if fi > 0 { for i in 0..<fi { c.buf[i] *= Float(i) / Float(fi) } }
        if fo > 0 { for k in 0..<fo { c.buf[c.count - 1 - k] *= Float(k) / Float(fo) } }
    }

    // MARK: Hits and moves

    public static func step(_ c: Context, surface: String) {
        var noise = NoiseSource(c.seed)
        var rng = VideoRandom(c.seed)
        let pitch: Double = rng.range(0.85, 1.15)
        var phase: Float = 0
        switch surface {
        case "snow":
            var hp = OnePole(cutoff: 900, sampleRate: Int(c.sr))
            for i in 0..<c.count {
                let t: Double = Double(i) / c.sr
                let grain: Float = noise.unit() > 0.82 ? 1 : 0.25
                c.buf[i] = hp.high(noise.next()) * grain * Float(exp(-t / 0.06)) * 0.7
            }
        case "sand", "beach", "desert":
            var lp = OnePole(cutoff: 2600, sampleRate: Int(c.sr))
            for i in 0..<c.count {
                let t: Double = Double(i) / c.sr
                let env: Double = t < 0.01 ? t / 0.01 : exp(-(t - 0.01) / 0.05)
                c.buf[i] = lp.low(noise.next()) * Float(env) * 0.6
            }
        case "stone", "city", "road", "dungeon", "castle", "room", "moon", "mars", "village":
            var bp = StateFilter(cutoff: 2400 * pitch, q: 2, sampleRate: Int(c.sr))
            for i in 0..<c.count {
                let t: Double = Double(i) / c.sr
                phase += Float(120 * pitch / c.sr)
                if phase >= 1 { phase -= 1 }
                let click: Float = bp.band(noise.next()) * Float(exp(-t / 0.012)) * 1.4
                let thump: Float = DSP.sine(phase, c.table) * Float(exp(-t / 0.03)) * 0.5
                c.buf[i] = click + thump
            }
        case "water", "lake", "ocean", "underwater":
            var bp = StateFilter(cutoff: 1500, q: 1.5, sampleRate: Int(c.sr))
            for i in 0..<c.count {
                let t: Double = Double(i) / c.sr
                c.buf[i] = bp.band(noise.next()) * Float(exp(-t / 0.08)) * 0.9
            }
        default:
            // Grass, earth, floors of leaves.
            var lp = OnePole(cutoff: 1300 * pitch, sampleRate: Int(c.sr))
            for i in 0..<c.count {
                let t: Double = Double(i) / c.sr
                phase += Float(80 * pitch / c.sr)
                if phase >= 1 { phase -= 1 }
                let rustle: Float = lp.low(noise.next()) * Float(exp(-t / 0.04)) * 0.8
                let thump: Float = DSP.sine(phase, c.table) * Float(exp(-t / 0.045)) * 0.55
                c.buf[i] = rustle + thump
            }
        }
    }

    public static func boing(_ c: Context) {
        var phase: Float = 0
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            let f: Double = 210 + 360 * (1 - exp(-t / 0.05)) + 70 * sin(2 * Double.pi * 21 * t) * exp(-t / 0.16)
            phase += Float(f / c.sr)
            if phase >= 1 { phase -= 1 }
            let env: Double = t < 0.005 ? t / 0.005 : exp(-t / 0.14)
            c.buf[i] = (DSP.sine(phase, c.table) + 0.2 * DSP.sine(phase * 2, c.table)) * Float(env) * 0.75
        }
    }

    public static func squish(_ c: Context) {
        var noise = NoiseSource(c.seed)
        var bp = StateFilter(cutoff: 500, q: 3, sampleRate: Int(c.sr))
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            let u: Double = t / c.duration
            if i % 32 == 0 { bp.set(cutoff: 350 + 900 * sin(Double.pi * u), q: 3, sampleRate: Int(c.sr)) }
            let env: Double = sin(Double.pi * Swift.min(u * 1.3, 1))
            c.buf[i] = bp.band(noise.next()) * Float(env) * 1.4
        }
    }

    public static func whoosh(_ c: Context) {
        var noise = NoiseSource(c.seed)
        var bp = StateFilter(cutoff: 400, q: 1.4, sampleRate: Int(c.sr))
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            let u: Double = t / c.duration
            if i % 32 == 0 { bp.set(cutoff: 300 + 2400 * sin(Double.pi * u), q: 1.4, sampleRate: Int(c.sr)) }
            let s: Double = sin(Double.pi * u)
            c.buf[i] = bp.band(noise.next()) * Float(s * s) * 1.3
        }
    }

    public static func whistle(_ c: Context) {
        var phase: Float = 0
        var noise = NoiseSource(c.seed)
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            let u: Double = t / c.duration
            let f: Double = 900 + 1500 * u
            phase += Float(f / c.sr)
            if phase >= 1 { phase -= 1 }
            let env: Double = Swift.min(u * 4, 1) * (1 - u * 0.3)
            c.buf[i] = (DSP.sine(phase, c.table) * 0.5 + noise.next() * 0.06) * Float(env)
        }
    }

    public static func bang(_ c: Context) {
        var noise = NoiseSource(c.seed)
        var lp = OnePole(cutoff: 2800, sampleRate: Int(c.sr))
        var low = OnePole(cutoff: 220, sampleRate: Int(c.sr))
        var phase: Float = 0
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            phase += Float((55 + 40 * exp(-t / 0.05)) / c.sr)
            if phase >= 1 { phase -= 1 }
            let burst: Float = lp.low(noise.next()) * Float(exp(-t / 0.07)) * 1.2
            let boom: Float = DSP.sine(phase, c.table) * Float(exp(-t / 0.3)) * 0.9
            let rumble: Float = low.low(noise.next()) * Float(exp(-t / 0.5)) * 1.5
            // Crackle: sparse sparks falling away.
            var crackle: Float = 0
            if t > 0.08 && noise.unit() > 0.9985 { crackle = noise.next() * Float(exp(-t / 0.6)) * 1.2 }
            c.buf[i] = burst + boom + rumble + crackle
        }
    }

    public static func chime(_ c: Context, sampleRate: Int) {
        let pitches: [Double] = [84, 88, 91, 96]
        for (k, p) in pitches.enumerated() {
            let note: [Float] = InstrumentSynth.render(.celesta, pitch: p, duration: 0.3, velocity: 0.8, sampleRate: sampleRate, seed: c.seed &+ UInt64(k))
            let start: Int = Int(Double(k) * 0.07 * c.sr)
            for j in 0..<note.count where start + j < c.count { c.buf[start + j] += note[j] * 1.6 }
        }
    }

    public static func pop(_ c: Context) {
        var phase: Float = 0
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            let f: Double = 180 + 800 * exp(-t / 0.018)
            phase += Float(f / c.sr)
            if phase >= 1 { phase -= 1 }
            c.buf[i] = DSP.sine(phase, c.table) * Float(exp(-t / 0.04)) * 0.8
        }
    }

    public static func blip(_ c: Context) {
        var phase: Float = 0
        var lp = OnePole(cutoff: 3500, sampleRate: Int(c.sr))
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            let f: Double = t < 0.07 ? 880 : 1320
            phase += Float(f / c.sr)
            if phase >= 1 { phase -= 1 }
            let sq: Float = phase < 0.5 ? 1 : -1
            let gate: Double = t < 0.06 || (t > 0.075 && t < 0.15) ? 1 : 0
            c.buf[i] = lp.low(sq) * Float(gate * exp(-t / 0.2)) * 0.35
        }
    }

    public static func clash(_ c: Context) {
        let ratios: [Double] = [1, 2.76, 5.4, 8.93, 13.34]
        var phases = [Float](repeating: 0, count: ratios.count)
        var noise = NoiseSource(c.seed)
        var hp = OnePole(cutoff: 3000, sampleRate: Int(c.sr))
        var rng = VideoRandom(c.seed)
        let base: Double = rng.range(480, 620)
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            var s: Float = 0
            for k in 0..<ratios.count {
                phases[k] += Float(Swift.min(base * ratios[k], c.sr * 0.45) / c.sr)
                if phases[k] >= 1 { phases[k] -= 1 }
                s += DSP.sine(phases[k], c.table) * Float(exp(-t / (0.3 / Double(k + 1)))) / Float(k + 1)
            }
            let scrape: Float = hp.high(noise.next()) * Float(exp(-t / 0.02))
            c.buf[i] = s * 0.6 + scrape * 0.8
        }
    }

    public static func thud(_ c: Context) {
        var noise = NoiseSource(c.seed)
        var lp = OnePole(cutoff: 320, sampleRate: Int(c.sr))
        var phase: Float = 0
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            phase += Float((45 + 30 * exp(-t / 0.04)) / c.sr)
            if phase >= 1 { phase -= 1 }
            let body: Float = DSP.sine(phase, c.table) * Float(exp(-t / 0.15))
            let hit: Float = lp.low(noise.next()) * Float(exp(-t / 0.05)) * 1.6
            c.buf[i] = DSP.soft((body + hit) * 1.3)
        }
    }

    public static func cheer(_ c: Context) {
        var noise = NoiseSource(c.seed)
        var rng = VideoRandom(c.seed)
        // A small crowd: voices are noise through moving vowel formants.
        var voices: [StateFilter] = []
        var rates: [Double] = []
        for _ in 0..<6 {
            voices.append(StateFilter(cutoff: rng.range(500, 1400), q: 4, sampleRate: Int(c.sr)))
            rates.append(rng.range(2, 6))
        }
        var claps: [Int] = []
        for _ in 0..<Int(c.duration * 14) { claps.append(rng.int(c.count)) }
        claps.sort()
        var clapIndex: Int = 0
        var clapAge: Int = 99999
        var clapFilter = StateFilter(cutoff: 1300, q: 1.2, sampleRate: Int(c.sr))
        var whistlePhase: Float = 0
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            let u: Double = t / c.duration
            let env: Double = Swift.min(u * 6, 1) * (1 - u * 0.6)
            let src: Float = noise.next()
            var s: Float = 0
            for k in 0..<voices.count {
                if i % 64 == 0 {
                    let wobble: Double = 600 + 700 * c.drift(t, rate: rates[k], salt: UInt64(k * 7 + 1))
                    voices[k].set(cutoff: wobble, q: 4, sampleRate: Int(c.sr))
                }
                s += voices[k].band(src)
            }
            while clapIndex < claps.count && claps[clapIndex] <= i {
                clapAge = 0
                clapIndex += 1
            }
            var clap: Float = 0
            if clapAge < Int(0.03 * c.sr) {
                clap = clapFilter.band(noise.next()) * Float(exp(-Double(clapAge) / (0.008 * c.sr))) * 1.5
            }
            clapAge += 1
            var whistle: Float = 0
            if u > 0.15 && u < 0.45 {
                let f: Double = 2200 + 900 * sin(Double.pi * (u - 0.15) / 0.3)
                whistlePhase += Float(f / c.sr)
                if whistlePhase >= 1 { whistlePhase -= 1 }
                whistle = DSP.sine(whistlePhase, c.table) * 0.08
            }
            c.buf[i] = (s * 0.5 + clap + whistle) * Float(env)
        }
    }

    public static func thunder(_ c: Context) {
        var noise = NoiseSource(c.seed)
        var brown: Float = 0
        var lp = OnePole(cutoff: 160, sampleRate: Int(c.sr))
        var crackFilter = OnePole(cutoff: 2000, sampleRate: Int(c.sr))
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            let w: Float = noise.next()
            brown = brown * 0.996 + w * 0.06
            let roll: Double = 0.4 + 0.6 * c.drift(t, rate: 3, salt: 11)
            let env: Double = (t < 0.05 ? t / 0.05 : exp(-(t - 0.05) / (c.duration * 0.45))) * roll
            let crack: Float = t < 0.12 ? crackFilter.high(w) * Float(exp(-t / 0.03)) * 1.5 : 0
            c.buf[i] = DSP.soft(lp.low(brown) * Float(env) * 9 + crack)
        }
    }

    public static func rumble(_ c: Context) {
        var noise = NoiseSource(c.seed)
        var brown: Float = 0
        var lp = OnePole(cutoff: 120, sampleRate: Int(c.sr))
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            brown = brown * 0.997 + noise.next() * 0.05
            let swell: Double = 0.6 + 0.4 * c.drift(t, rate: 0.7, salt: 3)
            c.buf[i] = lp.low(brown) * Float(swell) * 7
        }
        edges(c, fadeIn: 0.5, fadeOut: 0.6)
    }

    public static func rocketRoar(_ c: Context) {
        var noise = NoiseSource(c.seed)
        var brown: Float = 0
        var lp = OnePole(cutoff: 500, sampleRate: Int(c.sr))
        var hiss = OnePole(cutoff: 3500, sampleRate: Int(c.sr))
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            let w: Float = noise.next()
            brown = brown * 0.995 + w * 0.07
            let grow: Double = Swift.min(t / 1.2, 1)
            var crackle: Float = 0
            if noise.unit() > 0.997 { crackle = noise.next() * 0.8 }
            let s: Float = lp.low(brown) * 5 + hiss.low(w) * 0.35 + crackle
            c.buf[i] = DSP.soft(s * Float(0.4 + 0.6 * grow))
        }
        edges(c, fadeIn: 0.25, fadeOut: 0.6)
    }

    public static func twinkle(_ c: Context) {
        var rng = VideoRandom(c.seed)
        let pings: Int = 3
        for k in 0..<pings {
            let start: Int = Int(rng.range(0, Swift.max(c.duration - 0.25, 0.05)) * c.sr)
            let f: Double = rng.range(2400, 4200)
            var phase: Float = 0
            let len: Int = Int(0.25 * c.sr)
            for j in 0..<len where start + j < c.count {
                let t: Double = Double(j) / c.sr
                phase += Float(f / c.sr)
                if phase >= 1 { phase -= 1 }
                c.buf[start + j] += DSP.sine(phase, c.table) * Float(exp(-t / 0.07)) * 0.3 * Float(1 - Double(k) * 0.2)
            }
        }
    }

    // MARK: Machines

    public static func engine(_ c: Context) {
        var noise = NoiseSource(c.seed)
        var p1: Float = 0
        var p2: Float = 0
        var lp = StateFilter(cutoff: 600, q: 1.2, sampleRate: Int(c.sr))
        var rumbleFilter = OnePole(cutoff: 150, sampleRate: Int(c.sr))
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            let u: Double = t / c.duration
            // Revving up through the shot, with small wobbles of the throttle.
            let rpm: Double = 38 + 34 * Swift.min(u * 1.5, 1) + 3 * (c.drift(t, rate: 2, salt: 5) - 0.5)
            let i1: Float = Float(rpm * 2 / c.sr)
            p1 += i1
            if p1 >= 1 { p1 -= 1 }
            p2 += Float(rpm / c.sr)
            if p2 >= 1 { p2 -= 1 }
            if i % 64 == 0 { lp.set(cutoff: 300 + rpm * 9, q: 1.2, sampleRate: Int(c.sr)) }
            let s: Float = DSP.saw(p1, i1) + 0.6 * DSP.triangle(p2) + rumbleFilter.low(noise.next()) * 2
            c.buf[i] = DSP.soft(lp.low(s) * 1.4) * 0.8
        }
        edges(c, fadeIn: 0.3, fadeOut: 0.4)
    }

    public static func jet(_ c: Context) {
        var noise = NoiseSource(c.seed)
        var bp = StateFilter(cutoff: 1500, q: 1.2, sampleRate: Int(c.sr))
        var low = OnePole(cutoff: 200, sampleRate: Int(c.sr))
        var whine: Float = 0
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            if i % 64 == 0 { bp.set(cutoff: 1200 + 900 * c.drift(t, rate: 0.5, salt: 2), q: 1.2, sampleRate: Int(c.sr)) }
            whine += Float(2300 / c.sr)
            if whine >= 1 { whine -= 1 }
            let w: Float = noise.next()
            c.buf[i] = bp.band(w) * 0.9 + low.low(w) * 1.4 + DSP.sine(whine, c.table) * 0.05
        }
        edges(c, fadeIn: 0.4, fadeOut: 0.5)
    }

    public static func rotor(_ c: Context) {
        var noise = NoiseSource(c.seed)
        var lp = OnePole(cutoff: 400, sampleRate: Int(c.sr))
        var whine: Float = 0
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            let blade: Double = (t * 11).truncatingRemainder(dividingBy: 1)
            let chop: Double = exp(-blade / 0.12)
            whine += Float(950 / c.sr)
            if whine >= 1 { whine -= 1 }
            c.buf[i] = lp.low(noise.next()) * Float(chop) * 2.2 + DSP.sine(whine, c.table) * 0.04
        }
        edges(c, fadeIn: 0.4, fadeOut: 0.5)
    }

    // MARK: Ambiences

    public static func rain(_ c: Context) {
        var noise = NoiseSource(c.seed)
        var hp = OnePole(cutoff: 900, sampleRate: Int(c.sr))
        var lp = OnePole(cutoff: 7000, sampleRate: Int(c.sr))
        var dropPhase: Float = 0
        var dropAge: Int = 1 << 30
        var dropFreq: Float = 3000
        for i in 0..<c.count {
            let w: Float = noise.next()
            let hiss: Float = lp.low(hp.high(w)) * 0.35
            if noise.unit() > 0.9992 {
                dropAge = 0
                dropFreq = 2000 + noise.unit() * 2500
            }
            var drop: Float = 0
            if dropAge < 400 {
                dropPhase += dropFreq / Float(c.sr)
                if dropPhase >= 1 { dropPhase -= 1 }
                drop = DSP.sine(dropPhase, c.table) * Float(exp(-Double(dropAge) / 60)) * 0.25
            }
            dropAge += 1
            c.buf[i] = hiss + drop
        }
        edges(c, fadeIn: 0.4, fadeOut: 0.4)
    }

    public static func waves(_ c: Context) {
        var noise = NoiseSource(c.seed)
        var brown: Float = 0
        var lp = StateFilter(cutoff: 600, q: 0.7, sampleRate: Int(c.sr))
        var rng = VideoRandom(c.seed)
        let period: Double = rng.range(5.5, 7.5)
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            let phase: Double = (t / period + 0.3).truncatingRemainder(dividingBy: 1)
            // Slow rise, quick crash, a long wash back.
            let swell: Double = phase < 0.6 ? pow(phase / 0.6, 2) : exp(-(phase - 0.6) / 0.15)
            if i % 64 == 0 { lp.set(cutoff: 350 + 1600 * swell, q: 0.7, sampleRate: Int(c.sr)) }
            let w: Float = noise.next()
            brown = brown * 0.98 + w * 0.2
            c.buf[i] = (lp.low(brown) * 1.8 + lp.high(w) * 0.05) * Float(0.25 + 0.75 * swell)
        }
        edges(c, fadeIn: 0.8, fadeOut: 0.8)
    }

    public static func water(_ c: Context) {
        var noise = NoiseSource(c.seed)
        var bands: [StateFilter] = [StateFilter(cutoff: 700, q: 6, sampleRate: Int(c.sr)), StateFilter(cutoff: 1300, q: 6, sampleRate: Int(c.sr)),
                                    StateFilter(cutoff: 2100, q: 6, sampleRate: Int(c.sr))]
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            if i % 64 == 0 {
                for k in 0..<bands.count {
                    let f: Double = 500 + Double(k) * 700 + 600 * c.drift(t, rate: 9 + Double(k) * 3, salt: UInt64(k + 20))
                    bands[k].set(cutoff: f, q: 6, sampleRate: Int(c.sr))
                }
            }
            let w: Float = noise.next()
            var s: Float = 0
            for k in 0..<bands.count { s += bands[k].band(w) }
            c.buf[i] = s * 0.45
        }
        edges(c, fadeIn: 0.5, fadeOut: 0.5)
    }

    public static func city(_ c: Context) {
        var noise = NoiseSource(c.seed)
        var brown: Float = 0
        var low = OnePole(cutoff: 220, sampleRate: Int(c.sr))
        var pass = StateFilter(cutoff: 800, q: 0.8, sampleRate: Int(c.sr))
        var rng = VideoRandom(c.seed)
        var horns: [Int] = []
        var t0: Double = rng.range(1.5, 4)
        while t0 < c.duration - 0.6 {
            horns.append(Int(t0 * c.sr))
            t0 += rng.range(3, 7)
        }
        var hornPhase: Float = 0
        var hornPhase2: Float = 0
        var hornFilter = OnePole(cutoff: 1200, sampleRate: Int(c.sr))
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            let w: Float = noise.next()
            brown = brown * 0.995 + w * 0.05
            // Cars going by: swells of filtered noise.
            let traffic: Double = 0.3 + 0.7 * pow(c.drift(t, rate: 0.35, salt: 9), 2)
            var s: Float = low.low(brown) * 4 + pass.band(w) * Float(traffic) * 0.5
            for h in horns where i >= h && i < h + Int(0.35 * c.sr) {
                hornPhase += Float(392 / c.sr)
                if hornPhase >= 1 { hornPhase -= 1 }
                hornPhase2 += Float(494 / c.sr)
                if hornPhase2 >= 1 { hornPhase2 -= 1 }
                let sq: Float = (hornPhase < 0.5 ? 1 : -1) + (hornPhase2 < 0.5 ? 1 : -1)
                s += hornFilter.low(sq) * 0.05
            }
            c.buf[i] = s
        }
        edges(c, fadeIn: 0.5, fadeOut: 0.5)
    }

    public static func underwater(_ c: Context) {
        var noise = NoiseSource(c.seed)
        var brown: Float = 0
        var lp = OnePole(cutoff: 280, sampleRate: Int(c.sr))
        var rng = VideoRandom(c.seed)
        var bubbles: [(Int, Double)] = []
        var t0: Double = rng.range(0.2, 0.8)
        while t0 < c.duration - 0.1 {
            bubbles.append((Int(t0 * c.sr), rng.range(250, 600)))
            t0 += rng.range(0.15, 0.9)
        }
        for i in 0..<c.count {
            brown = brown * 0.996 + noise.next() * 0.05
            c.buf[i] = lp.low(brown) * 5
        }
        for (start, base) in bubbles {
            var phase: Float = 0
            let len: Int = Int(0.05 * c.sr)
            for j in 0..<len where start + j < c.count {
                let t: Double = Double(j) / c.sr
                phase += Float(base * (1 + t * 30) / c.sr)
                if phase >= 1 { phase -= 1 }
                c.buf[start + j] += DSP.sine(phase, c.table) * Float(exp(-t / 0.015)) * 0.25
            }
        }
        edges(c, fadeIn: 0.6, fadeOut: 0.6)
    }

    public static func spaceHum(_ c: Context) {
        var p1: Float = 0
        var p2: Float = 0
        var p3: Float = 0
        var noise = NoiseSource(c.seed)
        var hp = OnePole(cutoff: 4000, sampleRate: Int(c.sr))
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            p1 += Float(55 / c.sr)
            if p1 >= 1 { p1 -= 1 }
            p2 += Float(82.6 / c.sr)
            if p2 >= 1 { p2 -= 1 }
            p3 += Float(110.4 / c.sr)
            if p3 >= 1 { p3 -= 1 }
            let swell: Float = Float(0.6 + 0.4 * c.drift(t, rate: 0.2, salt: 4))
            let s: Float = DSP.sine(p1, c.table) * 0.5 + DSP.sine(p2, c.table) * 0.3 * swell + DSP.sine(p3, c.table) * 0.2
            c.buf[i] = s * 0.5 + hp.high(noise.next()) * 0.02
        }
        edges(c, fadeIn: 1.0, fadeOut: 1.0)
    }

    public static func wind(_ c: Context) {
        var noise = NoiseSource(c.seed)
        var bp = StateFilter(cutoff: 500, q: 1.6, sampleRate: Int(c.sr))
        var low = OnePole(cutoff: 300, sampleRate: Int(c.sr))
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            let gust: Double = c.drift(t, rate: 0.4, salt: 6)
            if i % 64 == 0 { bp.set(cutoff: 300 + 700 * gust, q: 1.6, sampleRate: Int(c.sr)) }
            let w: Float = noise.next()
            c.buf[i] = (bp.band(w) * 1.2 + low.low(w) * 0.5) * Float(0.3 + 0.7 * gust)
        }
        edges(c, fadeIn: 0.8, fadeOut: 0.8)
    }

    public static func drips(_ c: Context) {
        var noise = NoiseSource(c.seed)
        var brown: Float = 0
        var lp = OnePole(cutoff: 200, sampleRate: Int(c.sr))
        for i in 0..<c.count {
            brown = brown * 0.996 + noise.next() * 0.03
            c.buf[i] = lp.low(brown) * 2
        }
        var rng = VideoRandom(c.seed)
        var t0: Double = rng.range(0.2, 0.9)
        while t0 < c.duration - 0.1 {
            let start: Int = Int(t0 * c.sr)
            let f: Double = rng.range(1100, 1700)
            // The drop and two echoes off the walls.
            for (delay, gain) in [(0.0, 0.45), (0.19, 0.18), (0.38, 0.07)] {
                var phase: Float = 0
                let s0: Int = start + Int(delay * c.sr)
                let len: Int = Int(0.06 * c.sr)
                for j in 0..<len where s0 + j < c.count {
                    let t: Double = Double(j) / c.sr
                    phase += Float(f * (1 - 0.5 * Swift.min(t / 0.03, 1)) / c.sr)
                    if phase >= 1 { phase -= 1 }
                    c.buf[s0 + j] += DSP.sine(phase, c.table) * Float(exp(-t / 0.012) * gain)
                }
            }
            t0 += rng.range(0.5, 1.6)
        }
        edges(c, fadeIn: 0.4, fadeOut: 0.4)
    }

    public static func crickets(_ c: Context) {
        var rng = VideoRandom(c.seed)
        for k in 0..<3 {
            let f: Double = rng.range(4200, 5200)
            let every: Double = rng.range(0.55, 0.9)
            var t0: Double = rng.range(0, every)
            let gain: Float = Float(0.12 - Double(k) * 0.03)
            while t0 < c.duration - 0.15 {
                for pulse in 0..<3 {
                    let start: Int = Int((t0 + Double(pulse) * 0.028) * c.sr)
                    var phase: Float = 0
                    let len: Int = Int(0.016 * c.sr)
                    for j in 0..<len where start + j < c.count {
                        phase += Float(f / c.sr)
                        if phase >= 1 { phase -= 1 }
                        let env: Float = Float(sin(Double.pi * Double(j) / Double(len)))
                        c.buf[start + j] += DSP.sine(phase, c.table) * env * gain
                    }
                }
                t0 += every * rng.range(0.9, 1.1)
            }
        }
        var noise = NoiseSource(c.seed)
        var lp = OnePole(cutoff: 600, sampleRate: Int(c.sr))
        for i in 0..<c.count { c.buf[i] += lp.low(noise.next()) * 0.04 }
        edges(c, fadeIn: 0.5, fadeOut: 0.5)
    }

    public static func birds(_ c: Context) {
        var rng = VideoRandom(c.seed)
        var t0: Double = rng.range(0.2, 1.0)
        while t0 < c.duration - 0.6 {
            tweet(c, at: Int(t0 * c.sr), pitch: rng.range(0.8, 1.3))
            t0 += rng.range(0.8, 2.6)
        }
        var noise = NoiseSource(c.seed)
        var bp = StateFilter(cutoff: 2500, q: 0.6, sampleRate: Int(c.sr))
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            let leaves: Float = Float(0.3 + 0.7 * c.drift(t, rate: 0.5, salt: 8))
            c.buf[i] += bp.band(noise.next()) * 0.025 * leaves
        }
        edges(c, fadeIn: 0.5, fadeOut: 0.5)
    }

    // MARK: Voices

    /// A short song of two to five chirps starting at frame `start`.
    public static func tweet(_ c: Context, at start: Int, pitch: Double) {
        var rng = VideoRandom(c.seed &+ UInt64(start))
        let notes: Int = 2 + rng.int(4)
        var offset: Int = start
        for _ in 0..<notes {
            let len: Int = Int(rng.range(0.05, 0.11) * c.sr)
            let f0: Double = rng.range(2400, 3600) * pitch
            let f1: Double = f0 * rng.range(0.7, 1.4)
            var phase: Float = 0
            for j in 0..<len where offset + j < c.count && offset + j >= 0 {
                let u: Double = Double(j) / Double(len)
                let f: Double = f0 + (f1 - f0) * u
                phase += Float(f / c.sr)
                if phase >= 1 { phase -= 1 }
                c.buf[offset + j] += DSP.sine(phase, c.table) * Float(sin(Double.pi * u)) * 0.22
            }
            offset += len + Int(rng.range(0.02, 0.07) * c.sr)
        }
    }

    /// Voiced sound: a buzzing source through two formants that glide between vowels.
    public static func voiced(_ c: Context, pitch: (Double) -> Double, formants: (Double) -> (Double, Double), envelope: (Double) -> Double,
                       breath: Float, drive: Float) {
        var phase: Float = 0
        var noise = NoiseSource(c.seed)
        var f1 = StateFilter(cutoff: 600, q: 5, sampleRate: Int(c.sr))
        var f2 = StateFilter(cutoff: 1400, q: 6, sampleRate: Int(c.sr))
        for i in 0..<c.count {
            let u: Double = Double(i) / Double(c.count)
            let hz: Double = pitch(u)
            let inc: Float = Float(hz / c.sr)
            phase += inc
            if phase >= 1 { phase -= 1 }
            if i % 32 == 0 {
                let f: (Double, Double) = formants(u)
                f1.set(cutoff: f.0, q: 5, sampleRate: Int(c.sr))
                f2.set(cutoff: f.1, q: 6, sampleRate: Int(c.sr))
            }
            let src: Float = DSP.saw(phase, inc) + noise.next() * breath
            let s: Float = f1.band(src) + f2.band(src) * 0.6
            c.buf[i] = DSP.soft(s * drive) * Float(envelope(u)) * 0.9
        }
    }

    public static func meow(_ c: Context) {
        voiced(c, pitch: { (u: Double) -> Double in 480 + 300 * sin(Double.pi * Swift.min(u * 1.4, 1)) - 80 * u },
               formants: { (u: Double) -> (Double, Double) in u < 0.5 ? (500 + 700 * u * 2, 2200 - 900 * u * 2) : (1200 - 600 * (u - 0.5) * 2, 1300 - 400 * (u - 0.5) * 2) },
               envelope: { (u: Double) -> Double in Swift.min(u * 8, 1) * (u > 0.75 ? (1 - u) / 0.25 : 1) }, breath: 0.08, drive: 1.5)
    }

    public static func bark(_ c: Context) {
        voiced(c, pitch: { (u: Double) -> Double in 380 - 150 * u },
               formants: { (u: Double) -> (Double, Double) in (750 - 200 * u, 1500 - 300 * u) },
               envelope: { (u: Double) -> Double in Swift.min(u * 25, 1) * exp(-u * 4) }, breath: 0.5, drive: 2.5)
    }

    public static func growl(_ c: Context) {
        let seed: UInt64 = c.seed
        voiced(c, pitch: { (u: Double) -> Double in 75 + 25 * sin(Double.pi * u) + 12 * (VideoNoise.value(u * 40, 0.5, seed: seed) - 0.5) },
               formants: { (u: Double) -> (Double, Double) in (420 + 260 * sin(Double.pi * u), 950 + 300 * sin(Double.pi * u)) },
               envelope: { (u: Double) -> Double in Swift.min(u * 5, 1) * (u > 0.7 ? (1 - u) / 0.3 : 1) }, breath: 0.7, drive: 4)
    }

    public static func beep(_ c: Context) {
        var phase: Float = 0
        var lp = OnePole(cutoff: 2500, sampleRate: Int(c.sr))
        let tones: [Double] = [1046, 1318, 784, 1568]
        let each: Double = c.duration / Double(tones.count)
        for i in 0..<c.count {
            let t: Double = Double(i) / c.sr
            let k: Int = Swift.min(Int(t / each), tones.count - 1)
            phase += Float(tones[k] / c.sr)
            if phase >= 1 { phase -= 1 }
            let local: Double = t - Double(k) * each
            let gate: Double = local < each * 0.75 ? 1 : 0
            let sq: Float = phase < 0.5 ? 1 : -1
            c.buf[i] = lp.low(sq) * Float(gate) * 0.3
        }
    }
}
