import XCTest
@testable import JarvisCore

final class VideoSoundtrackTests: XCTestCase {
    let rate: Int = 22050

    private func peakAndRMS(_ s: [Float]) -> (Float, Float, Bool) {
        var peak: Float = 0
        var sum: Double = 0
        var finite: Bool = true
        for v in s {
            if !v.isFinite { finite = false; continue }
            peak = Swift.max(peak, Swift.abs(v))
            sum += Double(v) * Double(v)
        }
        return (peak, Float((sum / Double(Swift.max(s.count, 1))).squareRoot()), finite)
    }

    func testEveryInstrumentSounds() {
        for inst in Instrument.allCases {
            let pitch: Double = inst.isDrum ? 60 : (inst == .triangleBass || inst == .uprightBass || inst == .synthBass || inst == .bassoon ? 43 : 67)
            let s: [Float] = InstrumentSynth.render(inst, pitch: pitch, duration: 0.4, velocity: 0.8, sampleRate: rate, seed: 7)
            let (peak, rms, finite) = peakAndRMS(s)
            XCTAssertTrue(finite, "\(inst) produced NaN or infinity")
            XCTAssertGreaterThan(peak, 0.02, "\(inst) is silent")
            XCTAssertLessThan(peak, 1.6, "\(inst) is far too loud")
            XCTAssertGreaterThan(rms, 0.0005, "\(inst) has no body")
            XCTAssertEqual(s.count, Int((0.4 + inst.release) * Double(rate)), "\(inst) length")
        }
    }

    /// Fundamental frequency by autocorrelation (the first strong peak after lag zero).
    private func pitch(_ s: [Float], from: Int, length: Int) -> Double {
        let minLag: Int = rate / 1500
        let maxLag: Int = rate / 60
        var energy: Double = 0
        for i in from..<(from + length) { energy += Double(s[i]) * Double(s[i]) }
        var best: Int = minLag
        var bestValue: Double = -1
        var values: [Double] = []
        for lag in minLag...maxLag {
            var sum: Double = 0
            for i in from..<(from + length) { sum += Double(s[i]) * Double(s[i + lag]) }
            values.append(sum / Swift.max(energy, 1e-12))
        }
        // The first lag whose correlation is close to the strongest one avoids octave errors.
        let top: Double = values.max() ?? 0
        for (k, v) in values.enumerated() where v > top * 0.9 {
            if k > 0 && k + 1 < values.count && v >= values[k - 1] && v >= values[k + 1] {
                best = minLag + k
                bestValue = v
                break
            }
        }
        _ = bestValue
        return Double(rate) / Double(best)
    }

    func testPitchedInstrumentsPlayInTune() {
        for inst in [Instrument.organ, .flute, .pulseLead, .strings, .piano, .harp, .epiano, .brass] {
            let s: [Float] = InstrumentSynth.render(inst, pitch: 69, duration: 1.0, velocity: 0.8, sampleRate: rate, seed: 1)
            let hz: Double = pitch(s, from: rate / 5, length: rate / 5)
            XCTAssertEqual(hz, 440, accuracy: 12, "\(inst) plays \(hz) Hz for A440")
        }
        let low: [Float] = InstrumentSynth.render(.uprightBass, pitch: 45, duration: 1.0, velocity: 0.8, sampleRate: rate, seed: 1)
        XCTAssertEqual(pitch(low, from: rate / 10, length: rate / 4), 110, accuracy: 4)
    }

    func testEverySoundEffectRenders() {
        for kind in SoundFX.all {
            let length: Double = SoundFX.ambiences.contains(kind) ? 3 : 0.8
            let s: [Float] = SoundFX.render(kind, duration: length, sampleRate: rate, seed: 3, surface: "grass")
            let (peak, _, finite) = peakAndRMS(s)
            XCTAssertTrue(finite, "\(kind) produced NaN")
            XCTAssertGreaterThan(peak, 0.01, "\(kind) is silent")
            XCTAssertEqual(s.count, Int(length * Double(rate)), "\(kind) length")
        }
        for surface in ["snow", "sand", "stone", "water", "grass"] {
            let s: [Float] = SoundFX.render("step", duration: 0.12, sampleRate: rate, seed: 5, surface: surface)
            XCTAssertGreaterThan(peakAndRMS(s).0, 0.02, "step on \(surface)")
        }
    }

    func testComposerFitsTheVideoInEveryGenre() {
        let genres: [String] = ["chiptune", "orchestral", "playful", "pop", "piano", "cinematic", "electronic", "lofi", "rock", "jazz", "acoustic"]
        let moods: [String] = ["happy", "calm", "epic", "scary", "mysterious", "sad", "energetic", "funny", "romantic"]
        for (i, genre) in genres.enumerated() {
            for (j, mood) in moods.enumerated() where (i + j) % 3 == 0 || mood == "happy" {
                let spec = MusicSpec(mood: mood, genre: genre, tempo: 100, root: 60, minor: ["sad", "scary", "mysterious", "epic"].contains(mood),
                                     progression: [0, 4, 5, 3], seed: UInt64(i * 31 + j))
                for duration in [6.0, 15.0, 40.0] {
                    let score: Score = VideoComposer.compose(spec, duration: duration)
                    XCTAssertFalse(score.notes.isEmpty, "\(genre)/\(mood)")
                    XCTAssertLessThan(score.finalBarTime, duration - 0.5, "\(genre)/\(mood) final chord leaves no room")
                    XCTAssertGreaterThan(score.finalBarTime, duration * 0.6, "\(genre)/\(mood) ends far too early")
                    for n in score.notes {
                        XCTAssertGreaterThanOrEqual(n.time, 0)
                        XCTAssertLessThan(n.time, duration, "\(genre)/\(mood) note after the end")
                        XCTAssertTrue(n.pitch > 15 && n.pitch < 110, "\(genre) pitch \(n.pitch)")
                    }
                    let band = VideoComposer.band(genre: genre, mood: mood)
                    if let lead = band.lead {
                        XCTAssertTrue(score.notes.contains { $0.instrument == lead }, "\(genre)/\(mood) has no melody")
                    }
                }
            }
        }
    }

    func testMelodyStaysInTheKey() {
        let spec = MusicSpec(mood: "happy", genre: "pop", tempo: 110, root: 62, minor: false, progression: [0, 5, 3, 4], seed: 9)
        let score: Score = VideoComposer.compose(spec, duration: 20)
        let band = VideoComposer.band(genre: "pop", mood: "happy")
        let key: Set<Int> = Set(VideoComposer.scale(minor: false).map { ($0 + 62) % 12 })
        let melody: [ScoreNote] = score.notes.filter { $0.instrument == band.lead }
        XCTAssertGreaterThan(melody.count, 10)
        for n in melody { XCTAssertTrue(key.contains(Int(n.pitch) % 12), "melody note \(n.pitch) outside D major") }
        // The tune ends on the tonic.
        XCTAssertEqual(Int(melody.last!.pitch) % 12, 62 % 12)
    }

    func testSoundtrackForAPlanIsCleanAndFull() {
        var brief = VideoBrief.parse("a cartoon of a dog chasing a ball in a park with narration")
        brief.seconds = 10
        let plan = VideoPlanner.plan(brief)
        XCTAssertNotNil(plan.music)
        XCTAssertFalse(plan.sounds.isEmpty)
        XCTAssertTrue(plan.sounds.contains { $0.kind == "bark" }, "the dog never barks")
        let result = VideoSoundtrack.render(plan, sampleRate: rate)
        XCTAssertEqual(result.audio.frames, Int((plan.duration * Double(rate)).rounded(.up)))
        let s: AudioStats = result.stats
        XCTAssertTrue(s.finite)
        XCTAssertLessThanOrEqual(s.peak, 0.9)
        XCTAssertEqual(s.clipped, 0)
        XCTAssertGreaterThan(s.rms, 0.03, "soundtrack is too quiet")
        XCTAssertLessThan(s.silentFraction, 0.2, "soundtrack has gaps")
    }

    func testMusicDucksUnderSpeech() {
        let spec = MusicSpec(mood: "happy", genre: "orchestral", tempo: 100, root: 60, minor: false, progression: [0, 4, 5, 3], seed: 2)
        let score: Score = VideoComposer.compose(spec, duration: 12)
        var music: AudioBuffer = VideoComposer.render(score, sampleRate: rate, duration: 12, reverb: 0.3)
        let before: Float = music.rms(from: 4 * rate, to: 6 * rate)
        VideoSoundtrack.duck(&music, under: [4.0...6.0], amount: 0.3)
        let after: Float = music.rms(from: 4 * rate, to: 6 * rate)
        let outside: Float = music.rms(from: 8 * rate, to: 10 * rate)
        XCTAssertLessThan(after, before * 0.4)
        XCTAssertGreaterThan(outside, after * 1.5)
    }

    func testWAVRoundTripAndDeterminism() {
        var brief = VideoBrief.parse("pixel art cat jumping")
        brief.seconds = 5
        let plan = VideoPlanner.plan(brief)
        let a = VideoSoundtrack.render(plan, sampleRate: rate)
        let b = VideoSoundtrack.render(plan, sampleRate: rate)
        XCTAssertEqual(a.audio, b.audio, "the same plan must give the same soundtrack")
        let wav: Data = a.audio.wav()
        XCTAssertEqual(wav.count, 44 + a.audio.frames * 4)
        guard let back = AudioBuffer.fromWAV(wav) else { return XCTFail("WAV did not parse") }
        XCTAssertEqual(back.frames, a.audio.frames)
        XCTAssertEqual(back.sampleRate, rate)
        for i in stride(from: 0, to: back.frames, by: 997) {
            XCTAssertEqual(back.left[i], a.audio.left[i], accuracy: 1.0 / 16000)
        }
    }

    func testLimiterKeepsPeaksUnderTheCeiling() {
        var buffer = AudioBuffer(sampleRate: rate, frames: rate)
        for i in 0..<rate {
            let v: Float = Float(sin(Double(i) * 0.05)) * (i > rate / 2 ? 2.5 : 0.5)
            buffer.left[i] = v
            buffer.right[i] = -v
        }
        buffer.limit(ceiling: 0.89)
        XCTAssertLessThanOrEqual(buffer.peak, 0.891)
        // The quiet half is untouched apart from the release.
        XCTAssertEqual(buffer.left[rate / 8], Float(sin(Double(rate / 8) * 0.05)) * 0.5, accuracy: 0.001)
    }
}
