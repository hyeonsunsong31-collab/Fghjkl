import KyoraCore
import AVFoundation
import Speech
import os

/// Where microphone audio goes: a classic recognition request or an analyzer session.
protocol RecognitionAudioSink: AnyObject {
    func append(_ buffer: AVAudioPCMBuffer)
}

extension SFSpeechAudioBufferRecognitionRequest: RecognitionAudioSink {}

/// iOS 26's on-device speech-to-text (SpeechAnalyzer with SpeechTranscriber): Kyora's second
/// recogniser. It does not go through the classic recogniser (SFSpeechRecognizer), so it still
/// works where that one is unavailable or keeps failing on a device.
enum AnalyzerSupport {
    enum Failure: LocalizedError {
        case unsupportedDevice
        case unsupportedLanguage(String)
        case noAudioFormat
        var errorDescription: String? {
            switch self {
            case .unsupportedDevice: return "SpeechAnalyzer is not available on this device"
            case .unsupportedLanguage(let id): return "SpeechAnalyzer does not support \(id)"
            case .noAudioFormat: return "SpeechAnalyzer offered no audio format"
            }
        }
    }

    /// The device can run it at all.
    static var deviceSupported: Bool { SpeechTranscriber.isAvailable }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var preparedLocales: Set<String> = []
    nonisolated(unsafe) private static var statusText = "not used yet"

    /// What the analyzer's preparation is doing (for the input check).
    static var status: String {
        lock.lock(); defer { lock.unlock() }
        return statusText
    }

    private static func setStatus(_ text: String) {
        lock.lock(); statusText = text; lock.unlock()
    }

    private static func isPrepared(_ key: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return preparedLocales.contains(key)
    }

    private static func markPrepared(_ key: String) {
        lock.lock()
        preparedLocales.insert(key)
        statusText = "ready (\(key))"
        lock.unlock()
    }

    /// The supported locale for a language, its speech model installed (downloaded once).
    static func prepare(_ language: DetectedLanguage) async throws -> Locale {
        guard SpeechTranscriber.isAvailable else {
            setStatus("device not supported")
            throw Failure.unsupportedDevice
        }
        let wanted = Locale(identifier: language == .korean ? "ko-KR" : "en-GB")
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted) else {
            setStatus("\(wanted.identifier) not supported")
            throw Failure.unsupportedLanguage(wanted.identifier)
        }
        let key = locale.identifier
        if isPrepared(key) { return locale }
        let probe = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [probe]) {
            Log.voice.info("SpeechAnalyzer: downloading the speech model for \(key, privacy: .public)")
            setStatus("downloading the \(key) speech model")
            do {
                try await request.downloadAndInstall()
            } catch {
                setStatus("model download failed: \(describe(error))")
                throw error
            }
        }
        markPrepared(key)
        return locale
    }

    static func describe(_ error: Error) -> String {
        if let failure = error as? Failure { return failure.errorDescription ?? "SpeechAnalyzer failed" }
        let ns = error as NSError
        return "\(ns.domain) \(ns.code): \(ns.localizedDescription)"
    }
}

/// One utterance recognised by SpeechAnalyzer. Audio arrives on the microphone's thread and
/// is converted to the analyzer's format; text comes back through `onUpdate` (everything heard
/// so far), and `onEnd` fires once when the session is over — both on a background thread.
final class AnalyzerSession: RecognitionAudioSink, @unchecked Sendable {
    let language: DetectedLanguage
    private let lock = NSLock()
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var format: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var preroll: [AVAudioPCMBuffer] = []
    private var audioEnded = false
    private var cancelled = false
    private var analyzer: SpeechAnalyzer?
    private var work: Task<Void, Never>?

    init(language: DetectedLanguage) {
        self.language = language
    }

    func start(onUpdate: @escaping @Sendable (String, Bool) -> Void, onEnd: @escaping @Sendable (String?) -> Void) {
        let language = self.language
        work = Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let locale = try await AnalyzerSupport.prepare(language)
                guard let self else { return }
                try await self.run(locale: locale, onUpdate: onUpdate)
                onEnd(nil)
            } catch {
                onEnd(AnalyzerSupport.describe(error))
            }
        }
    }

    private func run(locale: Locale, onUpdate: @escaping @Sendable (String, Bool) -> Void) async throws {
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
        let modules: [any SpeechModule] = [transcriber]
        guard let target = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules) else {
            throw AnalyzerSupport.Failure.noAudioFormat
        }
        let (stream, input) = AsyncStream<AnalyzerInput>.makeStream()
        let analyzer = SpeechAnalyzer(modules: modules, options: nil)
        // From now on audio goes straight in; what was heard while starting goes first.
        guard let ended = install(target, input: input, analyzer: analyzer) else {
            input.finish()
            return
        }
        try await analyzer.start(inputSequence: stream)
        if ended { finishInput() }

        var committed = ""
        for try await result in transcriber.results {
            let piece = String(result.text.characters)
            let text: String
            if result.isFinal {
                committed += piece
                text = committed
            } else {
                text = committed + piece
            }
            onUpdate(text, false)
        }
        onUpdate(committed, true)
    }

    /// Connect the started analyzer: nil when the session was cancelled meanwhile, otherwise
    /// whether the utterance already ended while starting.
    private func install(_ target: AVAudioFormat, input: AsyncStream<AnalyzerInput>.Continuation, analyzer: SpeechAnalyzer) -> Bool? {
        lock.lock()
        defer { lock.unlock() }
        if cancelled { return nil }
        format = target
        continuation = input
        self.analyzer = analyzer
        let early = preroll
        preroll = []
        for buffer in early {
            if let converted = convertLocked(buffer) { input.yield(AnalyzerInput(buffer: converted)) }
        }
        return audioEnded
    }

    /// Microphone audio (the audio thread).
    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard !audioEnded, !cancelled else { return }
        guard let input = continuation else {
            // Still starting: keep up to ~2.5 s, so the first words are not lost.
            if preroll.count < 120, let copy = Self.copy(buffer) { preroll.append(copy) }
            return
        }
        if let converted = convertLocked(buffer) { input.yield(AnalyzerInput(buffer: converted)) }
    }

    /// The utterance is over: recognise what is left and finish.
    func endAudio() {
        lock.lock()
        let already = audioEnded
        audioEnded = true
        let started = continuation != nil
        lock.unlock()
        guard !already, started else { return }
        finishInput()
    }

    func cancel() {
        lock.lock()
        cancelled = true
        audioEnded = true
        let input = continuation
        continuation = nil
        let analyzer = self.analyzer
        lock.unlock()
        input?.finish()
        work?.cancel()
        if let analyzer { Task.detached { await analyzer.cancelAndFinishNow() } }
    }

    private func finishInput() {
        lock.lock()
        let input = continuation
        let analyzer = self.analyzer
        lock.unlock()
        input?.finish()
        guard let analyzer else { return }
        Task.detached {
            do {
                try await analyzer.finalizeAndFinishThroughEndOfInput()
            } catch {
                await analyzer.cancelAndFinishNow()
            }
        }
    }

    /// Convert to the analyzer's format with one converter for the whole stream (a fresh one per
    /// buffer would click at every boundary). Call with `lock` held.
    private func convertLocked(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let target = format, buffer.frameLength > 0 else { return nil }
        if buffer.format == target { return buffer }
        if converter == nil || converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: target)
        }
        guard let converter else { return nil }
        let ratio = target.sampleRate / max(1, buffer.format.sampleRate)
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 64)
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
        var consumed = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, inputStatus in
            if consumed {
                inputStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            inputStatus.pointee = .haveData
            return buffer
        }
        if status == .error || error != nil || out.frameLength == 0 { return nil }
        return out
    }

    private static func copy(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength) else { return nil }
        copy.frameLength = buffer.frameLength
        let channels = Int(buffer.format.channelCount)
        let frames = Int(buffer.frameLength)
        // Interleaved audio has one buffer holding every channel; deinterleaved has one per channel.
        let buffers: Int = buffer.format.isInterleaved ? 1 : channels
        let samples: Int = buffer.format.isInterleaved ? frames * channels : frames
        if let src = buffer.floatChannelData, let dst = copy.floatChannelData {
            for c in 0..<buffers { dst[c].update(from: src[c], count: samples) }
            return copy
        }
        if let src = buffer.int16ChannelData, let dst = copy.int16ChannelData {
            for c in 0..<buffers { dst[c].update(from: src[c], count: samples) }
            return copy
        }
        return nil
    }
}
