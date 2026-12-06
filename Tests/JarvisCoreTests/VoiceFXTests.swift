import XCTest
@testable import JarvisCore

final class VoiceFXTests: XCTestCase {
    private func speechLike(seconds: Double, rate: Double) -> [Float] {
        let n: Int = Int(seconds * rate)
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t: Double = Double(i) / rate
            // A voiced sound: 180 Hz with harmonics, gated into syllables.
            let gate: Double = sin(2 * Double.pi * 4 * t) > -0.2 ? 1 : 0
            let v: Double = 0.4 * sin(2 * Double.pi * 180 * t) + 0.2 * sin(2 * Double.pi * 360 * t) + 0.1 * sin(2 * Double.pi * 720 * t)
            out[i] = Float(v * gate * 0.8)
        }
        return out
    }

    private func rms(_ x: [Float]) -> Double {
        guard !x.isEmpty else { return 0 }
        var s: Double = 0
        for v in x { s += Double(v) * Double(v) }
        return (s / Double(x.count)).squareRoot()
    }

    func testSilenceStaysSilent() {
        let fx = VoiceFX(sampleRate: 24_000)
        let out: [Float] = fx.process([Float](repeating: 0, count: 4800))
        XCTAssertEqual(out.map { Swift.abs($0) }.max() ?? 0, 0, accuracy: 1e-9)
        XCTAssertEqual(fx.flush().map { Swift.abs($0) }.max() ?? 0, 0, accuracy: 1e-9)
    }

    func testAnImpulseEchoes() {
        let rate: Double = 24_000
        var impulse = [Float](repeating: 0, count: 2400)
        impulse[0] = 1
        let out: [Float] = VoiceFX.apply(impulse, sampleRate: rate)
        XCTAssertEqual(out.count, impulse.count + Int(0.3 * rate))
        // The first repeat arrives about 135 ms later, the second about 270 ms, quieter.
        func energy(around ms: Double) -> Double {
            let centre: Int = Int(ms / 1000 * rate)
            var e: Double = 0
            for i in Swift.max(0, centre - 300)..<Swift.min(out.count, centre + 300) { e += Double(out[i] * out[i]) }
            return e
        }
        let first: Double = energy(around: 135)
        let second: Double = energy(around: 270)
        let between: Double = energy(around: 210)
        XCTAssertGreaterThan(first, between * 3, "a clear echo at 135 ms")
        XCTAssertGreaterThan(first, second, "repeats die away")
        XCTAssertGreaterThan(second, 0)
    }

    func testSpeechKeepsItsLevelAndNeverClips() {
        let rate: Double = 24_000
        let voice: [Float] = speechLike(seconds: 1.5, rate: rate)
        let out: [Float] = VoiceFX.apply(voice, sampleRate: rate)
        let peak: Float = out.map { Swift.abs($0) }.max() ?? 0
        XCTAssertLessThanOrEqual(peak, 1)
        let ratio: Double = rms(Array(out.prefix(voice.count))) / rms(voice)
        XCTAssertGreaterThan(ratio, 0.6, "the voice must stay clear")
        XCTAssertLessThan(ratio, 1.35, "the colouring must not make it much louder")
        // It is coloured: the result differs clearly from the input.
        var diff: Double = 0
        for i in 0..<voice.count { diff += Swift.abs(Double(out[i] - voice[i])) }
        XCTAssertGreaterThan(diff / Double(voice.count), 0.01)
    }

    func testStreamingMatchesOneGo() {
        let rate: Double = 22_050
        let voice: [Float] = speechLike(seconds: 0.8, rate: rate)
        let whole: [Float] = VoiceFX.apply(voice, sampleRate: rate)
        let fx = VoiceFX(sampleRate: rate)
        var pieces: [Float] = []
        var start: Int = 0
        let sizes: [Int] = [512, 1024, 333, 4096, 77]
        var k: Int = 0
        while start < voice.count {
            let n: Int = Swift.min(sizes[k % sizes.count], voice.count - start)
            pieces += fx.process(Array(voice[start..<(start + n)]))
            start += n
            k += 1
        }
        pieces += fx.flush()
        XCTAssertEqual(pieces.count, whole.count)
        for i in stride(from: 0, to: whole.count, by: 97) {
            XCTAssertEqual(pieces[i], whole[i], accuracy: 1e-5)
        }
    }

    func testCleanSettingsChangeNothing() {
        let voice: [Float] = speechLike(seconds: 0.3, rate: 24_000)
        let out: [Float] = VoiceFX.apply(voice, sampleRate: 24_000, settings: .clean)
        XCTAssertEqual(out.count, voice.count)
        for i in stride(from: 0, to: voice.count, by: 13) { XCTAssertEqual(out[i], voice[i], accuracy: 1e-6) }
    }
}
