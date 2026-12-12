import Foundation

/// Loudness facts about a finished soundtrack, for the quality check.
public struct AudioStats: Equatable {
    public var duration: Double
    public var peak: Double
    public var rms: Double
    /// Share of 50 ms windows that are practically silent.
    public var silentFraction: Double
    /// Samples at or above full scale.
    public var clipped: Int
    public var finite: Bool

    public init(duration: Double, peak: Double, rms: Double, silentFraction: Double, clipped: Int, finite: Bool) {
        self.duration = duration
        self.peak = peak
        self.rms = rms
        self.silentFraction = silentFraction
        self.clipped = clipped
        self.finite = finite
    }
}

/// The whole soundtrack of a video: original music written for it, sound effects on the
/// action, the ambience of each place, mixed with the music ducked under narration.
public enum VideoSoundtrack {
    public struct Levels: Equatable {
        public var music: Double = 0.5
        public var effects: Double = 0.7
        public var ambience: Double = 0.3
        /// Music level while narration speaks (relative).
        public var duck: Double = 0.38

        public init(music: Double = 0.5, effects: Double = 0.7, ambience: Double = 0.3, duck: Double = 0.38) {
            self.music = music
            self.effects = effects
            self.ambience = ambience
            self.duck = duck
        }
    }

    public struct Result {
        public var audio: AudioBuffer
        public var score: Score?
        public var stats: AudioStats

        public init(audio: AudioBuffer, score: Score? = nil, stats: AudioStats) {
            self.audio = audio
            self.score = score
            self.stats = stats
        }
    }

    public static let defaultSampleRate: Int = 44100

    /// Renders music, effects and ambience for a plan. `speech` gives the moments a voice
    /// speaks (defaults to the plan's narration times) so the music can make room.
    public static func render(_ plan: VideoPlan, sampleRate: Int = defaultSampleRate, speech: [ClosedRange<Double>]? = nil,
                       levels: Levels = Levels()) -> Result {
        let duration: Double = Swift.max(plan.duration, 0.1)
        var mix = AudioBuffer(sampleRate: sampleRate, seconds: duration)
        var score: Score? = nil
        let ranges: [ClosedRange<Double>] = speech ?? plan.narration.map { $0.start...Swift.max($0.end, $0.start) }

        if let spec = plan.music {
            let s: Score = VideoComposer.compose(spec, duration: duration)
            score = s
            let band = VideoComposer.band(genre: spec.genre, mood: spec.mood)
            var music: AudioBuffer = VideoComposer.render(s, sampleRate: sampleRate, duration: duration, reverb: band.reverb)
            music.normalize(peak: 0.9)
            if !ranges.isEmpty { duck(&music, under: ranges, amount: levels.duck) }
            music.fade(inSeconds: 0.02, outSeconds: Swift.min(1.2, duration * 0.1))
            mix.add(music, gain: levels.music)
        }

        if !plan.sounds.isEmpty {
            let buses = effects(plan, sampleRate: sampleRate, duration: duration)
            mix.add(buses.effects, gain: levels.effects)
            mix.add(buses.ambience, gain: levels.ambience)
        }

        finish(&mix)
        return Result(audio: mix, score: score, stats: stats(mix))
    }

    /// Master stage: bring the mix to a steady loudness, limit the peaks so nothing clips,
    /// then short fades at both ends.
    public static func finish(_ buffer: inout AudioBuffer, loudness: Double = 0.16) {
        let rms: Float = buffer.rms()
        if rms > 1e-5 {
            let gain: Float = Swift.min(Float(loudness) / rms, 4)
            buffer.scale(gain)
        }
        buffer.limit(ceiling: 0.89)
        buffer.normalize(peak: 0.89, onlyDown: true)
        buffer.fade(inSeconds: 0.01, outSeconds: Swift.min(0.3, buffer.duration * 0.05))
    }

    /// Lowers the music while a voice speaks: down 0.2 s before, back up over 0.45 s after.
    public static func duck(_ music: inout AudioBuffer, under ranges: [ClosedRange<Double>], amount: Double) {
        let step: Int = 256
        let count: Int = music.frames / step + 2
        var points = [Float](repeating: 1, count: count)
        let sr: Double = Double(music.sampleRate)
        for k in 0..<count {
            let t: Double = Double(k * step) / sr
            var w: Double = 0
            for r in ranges {
                var v: Double = 0
                if t >= r.lowerBound && t <= r.upperBound {
                    v = 1
                } else if t < r.lowerBound && t > r.lowerBound - 0.2 {
                    v = 1 - (r.lowerBound - t) / 0.2
                } else if t > r.upperBound && t < r.upperBound + 0.45 {
                    v = 1 - (t - r.upperBound) / 0.45
                }
                w = Swift.max(w, v)
            }
            points[k] = Float(1 - (1 - amount) * w)
        }
        music.applyGain(points: points, step: step)
    }

    /// The setting playing at a time (footsteps sound like the ground they land on).
    public static func setting(_ plan: VideoPlan, at t: Double) -> String {
        plan.shot(at: Swift.min(Swift.max(t, 0), Swift.max(plan.duration - 1e-6, 0))).shot.setting
    }

    /// Effects and ambience buses, each sound levelled before its cue gain.
    public static func effects(_ plan: VideoPlan, sampleRate: Int, duration: Double) -> (effects: AudioBuffer, ambience: AudioBuffer) {
        var fx = AudioBuffer(sampleRate: sampleRate, seconds: duration)
        var amb = AudioBuffer(sampleRate: sampleRate, seconds: duration)
        var cache: [String: [Float]] = [:]
        let sr: Double = Double(sampleRate)
        var stepIndex: Int = 0
        for cue in plan.sounds {
            let start: Int = Int((cue.time * sr).rounded())
            guard start < fx.frames else { continue }
            let length: Double = Swift.min(cue.duration, duration - cue.time + 0.05)
            guard length > 0.01 else { continue }
            let ambient: Bool = SoundFX.ambiences.contains(cue.kind) || ["engine", "jet", "rotor", "roar"].contains(cue.kind)
            let surface: String = cue.kind == "step" ? setting(plan, at: cue.time) : ""
            // Four takes of a footstep so a walk does not sound like a machine.
            var variant: Int = 0
            if cue.kind == "step" {
                variant = stepIndex % 4
                stepIndex += 1
            }
            let key: String = "\(cue.kind)|\(surface)|\(Int((length * 20).rounded()))|\(variant)"
            var samples: [Float]
            if let hit = cache[key] {
                samples = hit
            } else {
                samples = SoundFX.render(cue.kind, duration: length, sampleRate: sampleRate, seed: plan.seed &+ VideoRandom.seed(key), surface: surface)
                level(&samples, ambient: ambient)
                if length < 3 { cache[key] = samples }
            }
            if ambient {
                amb.add(samples, at: start, gain: cue.gain * 2, pan: cue.pan)
            } else {
                fx.add(samples, at: start, gain: cue.gain * 1.6, pan: cue.pan)
            }
        }
        // Rooms, caves and halls answer back.
        let main: String = plan.shots.first?.setting ?? ""
        let roomSize: Double
        switch main {
        case "dungeon": roomSize = 0.86
        case "castle", "room": roomSize = 0.7
        default: roomSize = 0
        }
        if roomSize > 0 {
            let wet: AudioBuffer = Reverb(sampleRate: sampleRate, roomSize: roomSize, damping: 0.3).process(fx, tail: 0)
            fx.add(wet, gain: main == "dungeon" ? 0.9 : 0.5)
        }
        return (fx, amb)
    }

    /// Effects to a common peak, ambiences to a common loudness.
    public static func level(_ samples: inout [Float], ambient: Bool) {
        var peak: Float = 0
        var sum: Double = 0
        for v in samples {
            let a: Float = Swift.abs(v)
            if a > peak { peak = a }
            sum += Double(v) * Double(v)
        }
        guard peak > 1e-6 else { return }
        var g: Float
        if ambient {
            let rms: Double = (sum / Double(Swift.max(samples.count, 1))).squareRoot()
            g = Float(0.12 / Swift.max(rms, 1e-6))
            if g * peak > 0.9 { g = 0.9 / peak }
        } else {
            g = 0.8 / peak
        }
        for i in 0..<samples.count { samples[i] *= g }
    }

    public static func stats(_ buffer: AudioBuffer) -> AudioStats {
        var finite: Bool = true
        var clipped: Int = 0
        var peak: Float = 0
        var silentWindows: Int = 0
        let window: Int = Swift.max(1, buffer.sampleRate / 20)
        var windows: Int = 0
        buffer.left.withUnsafeBufferPointer { l in
            buffer.right.withUnsafeBufferPointer { r in
                var i: Int = 0
                while i < buffer.frames {
                    let end: Int = Swift.min(i + window, buffer.frames)
                    var loud: Float = 0
                    for j in i..<end {
                        let a: Float = Swift.max(Swift.abs(l[j]), Swift.abs(r[j]))
                        if !a.isFinite { finite = false; continue }
                        if a >= 0.999 { clipped += 1 }
                        if a > loud { loud = a }
                    }
                    if loud > peak { peak = loud }
                    if loud < 0.003 { silentWindows += 1 }
                    windows += 1
                    i = end
                }
            }
        }
        return AudioStats(duration: buffer.duration, peak: Double(peak), rms: Double(buffer.rms()),
                          silentFraction: windows > 0 ? Double(silentWindows) / Double(windows) : 1, clipped: clipped, finite: finite)
    }
}
