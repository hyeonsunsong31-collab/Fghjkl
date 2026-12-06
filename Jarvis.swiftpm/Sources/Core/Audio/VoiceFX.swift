import Foundation

/// The colour of Kyora's voice: a clear British woman's voice given a light synthetic
/// texture — a faint metallic resonance and shimmer, a soft doubled echo and a little room —
/// so it sounds like an AI speaking from a hologram while every word stays easy to follow.
///
/// Streaming: one processor per utterance; feed the pieces in order with `process`, then
/// `flush` for the echo's tail. Works on mono floats at any sample rate.
final class VoiceFX: @unchecked Sendable {
    struct Settings: Equatable {
        /// Ring-modulation shimmer: carrier frequency (Hz) and depth (0…1).
        var shimmerHz: Double = 55
        var shimmerDepth: Double = 0.16
        /// Short comb resonance (the metallic "robot" body): delay, feedback, mix.
        var combMilliseconds: Double = 9.5
        var combFeedback: Double = 0.42
        var combMix: Double = 0.24
        /// The echo: delay, feedback (repeats) and mix.
        var echoMilliseconds: Double = 135
        var echoFeedback: Double = 0.32
        var echoMix: Double = 0.24
        /// A second, shorter tap for a hint of room.
        var roomMilliseconds: Double = 47
        var roomMix: Double = 0.12
        /// Seconds of tail kept after the voice stops (the echo dying away).
        var tail: Double = 0.3
        /// Final level so the effect never makes the voice louder than it was.
        var outputGain: Double = 0.82

        static let kyora = Settings()
        /// No colouring at all (for comparisons and an "off" setting).
        static let clean = Settings(shimmerDepth: 0, combMix: 0, echoMix: 0, roomMix: 0, tail: 0, outputGain: 1)
    }

    let settings: Settings
    let sampleRate: Double
    private var comb: [Float]
    private var combIndex: Int = 0
    private var echo: [Float]
    private var echoIndex: Int = 0
    private var room: [Float]
    private var roomIndex: Int = 0
    private var phase: Double = 0
    private var highPass: (x: Float, y: Float) = (0, 0)

    init(sampleRate: Double, settings: Settings = .kyora) {
        self.sampleRate = Swift.max(sampleRate, 8000)
        self.settings = settings
        comb = [Float](repeating: 0, count: Swift.max(1, Int(settings.combMilliseconds / 1000 * self.sampleRate)))
        echo = [Float](repeating: 0, count: Swift.max(1, Int(settings.echoMilliseconds / 1000 * self.sampleRate)))
        room = [Float](repeating: 0, count: Swift.max(1, Int(settings.roomMilliseconds / 1000 * self.sampleRate)))
    }

    /// The next piece of the utterance, coloured.
    func process(_ input: [Float]) -> [Float] {
        var out = [Float](repeating: 0, count: input.count)
        let s: Settings = settings
        let shimmerStep: Double = 2 * Double.pi * s.shimmerHz / sampleRate
        let shimmerDepth: Float = Float(s.shimmerDepth)
        let combFeedback: Float = Float(s.combFeedback)
        let combMix: Float = Float(s.combMix)
        let echoFeedback: Float = Float(s.echoFeedback)
        let echoMix: Float = Float(s.echoMix)
        let roomMix: Float = Float(s.roomMix)
        let gain: Float = Float(s.outputGain)
        // A gentle high-pass (about 90 Hz) keeps the echo from booming.
        let hpA: Float = Float(1 / (1 + 2 * Double.pi * 90 / sampleRate))
        let combCount: Int = comb.count
        let echoCount: Int = echo.count
        let roomCount: Int = room.count
        input.withUnsafeBufferPointer { (src: UnsafeBufferPointer<Float>) in
            out.withUnsafeMutableBufferPointer { (dst: inout UnsafeMutableBufferPointer<Float>) in
                comb.withUnsafeMutableBufferPointer { (cb: inout UnsafeMutableBufferPointer<Float>) in
                    echo.withUnsafeMutableBufferPointer { (eb: inout UnsafeMutableBufferPointer<Float>) in
                        room.withUnsafeMutableBufferPointer { (rb: inout UnsafeMutableBufferPointer<Float>) in
                            var i: Int = 0
                            let n: Int = src.count
                            while i < n {
                                let dry: Float = src[i]
                                // Shimmer: a slow ring modulation mixed under the voice.
                                let carrier: Float = Float(sin(phase))
                                phase += shimmerStep
                                if phase > 2 * Double.pi { phase -= 2 * Double.pi }
                                let shimmered: Float = dry * (1 - shimmerDepth + shimmerDepth * carrier)
                                // Metallic body: a short feedback comb.
                                let combOut: Float = cb[combIndex]
                                cb[combIndex] = shimmered + combOut * combFeedback
                                combIndex += 1
                                if combIndex >= combCount { combIndex = 0 }
                                let body: Float = shimmered + combOut * combMix
                                // High-pass before the echo.
                                let hp: Float = hpA * (highPass.y + body - highPass.x)
                                highPass = (body, hp)
                                // Echo with repeats, and one short room tap.
                                let echoOut: Float = eb[echoIndex]
                                eb[echoIndex] = hp + echoOut * echoFeedback
                                echoIndex += 1
                                if echoIndex >= echoCount { echoIndex = 0 }
                                let roomOut: Float = rb[roomIndex]
                                rb[roomIndex] = hp
                                roomIndex += 1
                                if roomIndex >= roomCount { roomIndex = 0 }
                                let mixed: Float = body + echoOut * echoMix + roomOut * roomMix
                                dst[i] = Swift.min(Swift.max(mixed * gain, -1), 1)
                                i += 1
                            }
                        }
                    }
                }
            }
        }
        return out
    }

    /// The echo's tail after the last piece (silence in, so only the repeats come out).
    func flush() -> [Float] {
        let count: Int = Int(settings.tail * sampleRate)
        guard count > 0 else { return [] }
        var tail: [Float] = process([Float](repeating: 0, count: count))
        // Fade the very end so the cut is never heard.
        let fade: Int = Swift.min(count, Int(0.08 * sampleRate))
        var k: Int = 0
        while k < fade {
            let idx: Int = count - fade + k
            tail[idx] *= Float(fade - k) / Float(fade)
            k += 1
        }
        return tail
    }

    /// A whole utterance at once: coloured, with its tail.
    static func apply(_ samples: [Float], sampleRate: Double, settings: Settings = .kyora) -> [Float] {
        guard !samples.isEmpty else { return samples }
        let fx = VoiceFX(sampleRate: sampleRate, settings: settings)
        return fx.process(samples) + fx.flush()
    }
}
