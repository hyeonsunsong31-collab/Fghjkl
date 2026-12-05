import XCTest
@testable import JarvisCore

/// The voice signature: the voice that talks to Jarvis vs other voices.
final class VoiceSignatureTests: XCTestCase {
    /// A crude formant synthesiser: a glottal pulse train through three vowel resonances.
    /// `tract` scales the formants (a shorter vocal tract → higher formants).
    struct Speaker {
        var pitch: Double
        var tract: Double
    }

    static let vowels: [[Double]] = [[730, 1090, 2440], [270, 2290, 3010], [300, 870, 2240], [530, 1840, 2480], [570, 840, 2410]]

    static func utterance(_ speaker: Speaker, seed: UInt64, seconds: Double = 2.4) -> [Float] {
        var rng = SplitMix(seed)
        let rate: Double = 16_000
        let total = Int(seconds * rate)
        var out = [Float](repeating: 0, count: total)
        let segment = Int(0.16 * rate)
        var phase: Double = 0
        var state = [[Double]](repeating: [0, 0], count: 3)
        var vowel = Self.vowels[Int(rng.next() % 5)]
        for n in 0..<total {
            if n % segment == 0 { vowel = Self.vowels[Int(rng.next() % 5)] }
            // Declining pitch with a little jitter.
            let progress = Double(n) / Double(total)
            let f0 = speaker.pitch * (1.08 - 0.16 * progress) * (1 + 0.01 * (rng.unit() - 0.5))
            phase += f0 / rate
            var source: Double = 0
            if phase >= 1 {
                phase -= 1
                source = 1
            }
            source += 0.02 * (rng.unit() - 0.5)
            var x = source
            for k in 0..<3 {
                let f = vowel[k] * speaker.tract
                let bandwidth = 80.0 + 40 * Double(k)
                let r = exp(-Double.pi * bandwidth / rate)
                let theta = 2 * Double.pi * f / rate
                let a1 = 2 * r * cos(theta)
                let a2 = -r * r
                let y = x + a1 * state[k][0] + a2 * state[k][1]
                state[k][1] = state[k][0]
                state[k][0] = y
                x = y * (1 - r)
            }
            out[n] = Float(x * 0.3)
        }
        // Normalise to a speaking level, then quiet before and after, as a microphone gives.
        let peak: Float = out.map { abs($0) }.max() ?? 1
        if peak > 0 { out = out.map { $0 * 0.3 / peak } }
        let pad = [Float](repeating: 0, count: Int(0.3 * rate)).map { _ in Float(rng.unit() - 0.5) * 0.0004 }
        return pad + out + pad
    }

    struct SplitMix {
        var state: UInt64
        init(_ seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
        mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    }

    private func utterance(_ speaker: Speaker, seed: UInt64, seconds: Double = 2.4) -> [Float] {
        Self.utterance(speaker, seed: seed, seconds: seconds)
    }

    func testPitchIsMeasured() {
        for target in [110.0, 180.0, 240.0] {
            let f = VoiceAnalyzer.features(utterance(Speaker(pitch: target, tract: 1), seed: 7))
            XCTAssertNotNil(f)
            // The synthetic pitch declines from 1.08× to 0.92×; the median is near the target.
            XCTAssertEqual(f?.pitchHz ?? 0, target, accuracy: target * 0.06, "\(target) Hz")
            XCTAssertGreaterThan(f?.voicedSeconds ?? 0, 1.5)
        }
    }

    func testSilenceAndShortSoundsGiveNothing() {
        XCTAssertNil(VoiceAnalyzer.features([Float](repeating: 0, count: 16_000)))
        XCTAssertNil(VoiceAnalyzer.features(Array(utterance(Speaker(pitch: 120, tract: 1), seed: 1, seconds: 0.2))))
    }

    func testSameVoiceMatchesAndOtherVoicesDoNot() {
        let owner = Speaker(pitch: 115, tract: 1.0)
        var profile = VoiceProfile()
        for seed in UInt64(1)...6 {
            guard let f = VoiceAnalyzer.features(utterance(owner, seed: seed)) else { return XCTFail("no features") }
            profile.add(f)
        }
        XCTAssertTrue(profile.isReady)
        // New sentences in the owner's voice.
        for seed in UInt64(20)...24 {
            let f = VoiceAnalyzer.features(utterance(owner, seed: seed))!
            XCTAssertGreaterThan(profile.similarity(f) ?? 0, 0.6, "owner, seed \(seed): d=\(profile.distance(f) ?? -1)")
        }
        // A higher voice with a shorter vocal tract, and a deep voice.
        for other in [Speaker(pitch: 220, tract: 1.18), Speaker(pitch: 85, tract: 0.9)] {
            let f = VoiceAnalyzer.features(utterance(other, seed: 40))!
            XCTAssertLessThan(profile.similarity(f) ?? 1, 0.2, "other \(other.pitch) Hz: d=\(profile.distance(f) ?? -1)")
            XCTAssertTrue(profile.differentSpeakers(f, VoiceAnalyzer.features(utterance(owner, seed: 41))!))
        }
        XCTAssertFalse(profile.differentSpeakers(VoiceAnalyzer.features(utterance(owner, seed: 50))!,
                                                 VoiceAnalyzer.features(utterance(owner, seed: 51))!))
    }

    func testProfileNeedsThreeUtterancesAndSurvivesSaving() throws {
        var profile = VoiceProfile()
        let f = VoiceAnalyzer.features(utterance(Speaker(pitch: 130, tract: 1), seed: 3))!
        profile.add(f)
        profile.add(f)
        XCTAssertNil(profile.similarity(f))
        profile.add(f)
        XCTAssertNotNil(profile.similarity(f))
        let back = try JSONDecoder().decode(VoiceProfile.self, from: JSONEncoder().encode(profile))
        XCTAssertEqual(back.count, 3)
        XCTAssertEqual(back.similarity(f) ?? 0, profile.similarity(f) ?? 1, accuracy: 1e-9)
    }

    func testResamplingKeepsDurationAndPitch() {
        // 48 kHz audio, as iPad microphones deliver, resampled to 16 kHz.
        let rate = 48_000.0
        let tone: [Float] = (0..<Int(rate)).map { Float(0.3 * sin(2 * Double.pi * 150 * Double($0) / rate)) }
        let resampled = VoiceAnalyzer.resample(tone, from: rate)
        XCTAssertEqual(resampled.count, 16_000, accuracy: 2)
        XCTAssertEqual(VoiceAnalyzer.pitch(resampled, at: 4000) ?? 0, 150, accuracy: 3)
        XCTAssertEqual(VoiceAnalyzer.resample(tone, from: 16_000).count, tone.count)
    }
}
