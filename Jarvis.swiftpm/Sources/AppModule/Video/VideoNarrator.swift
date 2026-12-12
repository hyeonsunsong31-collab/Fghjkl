import KyoraCore
import Foundation
import AVFoundation
import os

/// One spoken line of a video's narration, ready to mix.
struct NarrationLine {
    var start: Double
    var samples: [Float]
    var seconds: Double
}

/// The spoken lines of a video, recorded on the device: the neural British voice for English
/// when it is installed, otherwise the best system voice of the language. Nothing is played.
enum VideoNarrator {
    typealias Line = NarrationLine

    /// Every narration line as mono samples at `sampleRate`.
    @MainActor
    static func record(_ lines: [TimedText], korean: Bool, sampleRate: Int) async -> [Line] {
        var out: [Line] = []
        for line in lines {
            let text: String = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { continue }
            if Task.isCancelled { break }
            var voice: [Float] = []
            var rate: Double = 0
            if !korean && JarvisController.shared.speech.kokoroReady {
                voice = await neural(text)
                rate = 24_000
            }
            if voice.isEmpty {
                let system: (samples: [Float], rate: Double) = await systemVoice(text, korean: korean)
                voice = system.samples
                rate = system.rate
            }
            if voice.isEmpty || rate <= 0 { continue }
            let samples: [Float] = resample(voice, from: rate, to: Double(sampleRate))
            let seconds: Double = Double(samples.count) / Double(sampleRate)
            out.append(Line(start: line.start, samples: samples, seconds: seconds))
        }
        return out
    }

    /// English narration in the neural British voice (24 kHz), or nothing if it fails.
    @MainActor
    private static func neural(_ text: String) async -> [Float] {
        do {
            return try await KokoroEngine.shared.synthesize(text, voice: KokoroEngine.defaultVoice, speed: 0.95)
        } catch {
            return []
        }
    }

    /// The narration mixed into a soundtrack (centred, a little louder than the music).
    static func mix(_ lines: [Line], into buffer: inout AudioBuffer) {
        for line in lines {
            let start: Int = Int(line.start * Double(buffer.sampleRate))
            buffer.add(line.samples, at: start, gain: 0.9, pan: 0)
        }
    }

    /// When each line is heard (for ducking the music under it).
    static func ranges(_ lines: [Line]) -> [ClosedRange<Double>] {
        lines.map { $0.start...($0.start + Swift.max($0.seconds, 0.1)) }
    }

    @MainActor
    private static func systemVoice(_ text: String, korean: Bool) async -> (samples: [Float], rate: Double) {
        let synthesizer = AVSpeechSynthesizer()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = SpeechOutputService.bestVoice(for: korean ? .korean : .english)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.96
        let collector = NarrationCollector()
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            collector.arm(c)
            synthesizer.write(utterance) { @Sendable (buffer: AVAudioBuffer) in
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                if pcm.frameLength == 0 {
                    collector.finish()
                } else {
                    collector.add(pcm)
                }
            }
            // Some voices never send the closing empty buffer.
            let limit: Double = 4 + Double(text.count) * 0.12
            DispatchQueue.main.asyncAfter(deadline: .now() + limit) { collector.finish() }
        }
        withExtendedLifetime(synthesizer) {}
        return collector.result
    }

    /// Linear-interpolation resampling (speech only needs this much).
    static func resample(_ samples: [Float], from source: Double, to target: Double) -> [Float] {
        guard source > 0, target > 0, !samples.isEmpty else { return samples }
        if Swift.abs(source - target) < 0.5 { return samples }
        let ratio: Double = source / target
        let count: Int = Int(Double(samples.count) / ratio)
        var out = [Float](repeating: 0, count: count)
        samples.withUnsafeBufferPointer { (src: UnsafeBufferPointer<Float>) in
            out.withUnsafeMutableBufferPointer { (dst: inout UnsafeMutableBufferPointer<Float>) in
                var i: Int = 0
                let last: Int = src.count - 1
                while i < count {
                    let p: Double = Double(i) * ratio
                    let k: Int = Swift.min(Int(p), last)
                    let f: Float = Float(p - Double(k))
                    let a: Float = src[k]
                    let b: Float = src[Swift.min(k + 1, last)]
                    dst[i] = a + (b - a) * f
                    i += 1
                }
            }
        }
        return out
    }
}

/// Collects rendered speech as mono float samples (called on the synthesizer's queue).
private final class NarrationCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?
    private var samples: [Float] = []
    private var rate: Double = 0

    var result: (samples: [Float], rate: Double) {
        lock.lock()
        defer { lock.unlock() }
        return (samples, rate)
    }

    func arm(_ c: CheckedContinuation<Void, Never>) {
        lock.lock()
        continuation = c
        lock.unlock()
    }

    func add(_ pcm: AVAudioPCMBuffer) {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: pcm.format.sampleRate, channels: 1) else { return }
        let converted: AVAudioPCMBuffer? = pcm.format == format ? pcm : AudioEngineHub.convert(pcm, to: format)
        guard let converted, let data = converted.floatChannelData else { return }
        let chunk: [Float] = Array(UnsafeBufferPointer(start: data[0], count: Int(converted.frameLength)))
        lock.lock()
        if rate == 0 { rate = format.sampleRate }
        if format.sampleRate == rate { samples += chunk }
        lock.unlock()
    }

    func finish() {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume()
    }
}
