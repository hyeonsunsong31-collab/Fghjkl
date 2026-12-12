import KyoraCore
import AVFoundation

/// Generation counter readable from any thread (the synthesizer calls back on its own queue).
private final class PlaybackToken: @unchecked Sendable {
    private let lock = NSLock()
    private var current = 0
    var value: Int { lock.lock(); defer { lock.unlock() }; return current }
    func advance() { lock.lock(); current += 1; lock.unlock() }
}

/// Renders system-voice speech into buffers on its own serial queue. `AVSpeechSynthesizer.write`
/// loads the voice and synthesises the sentence before it returns; on the main thread that froze
/// the screen and the keyboard for up to several seconds every time Kyora spoke.
private final class SpeechRenderer: @unchecked Sendable {
    static let shared = SpeechRenderer()
    let queue = DispatchQueue(label: "jarvis.speech-render", qos: .userInitiated)
    /// Used only on `queue`.
    private var synthesizer: AVSpeechSynthesizer?

    /// Everything about the utterance — finding the voice included, which can scan every
    /// installed voice — happens on this queue, never on the main thread.
    func render(_ spec: UtteranceSpec, _ callback: @escaping @Sendable (AVAudioBuffer) -> Void) {
        queue.async {
            let synth: AVSpeechSynthesizer
            if let existing = self.synthesizer {
                synth = existing
            } else {
                synth = AVSpeechSynthesizer()
                self.synthesizer = synth
            }
            CrashLog.breadcrumb("speech: rendering off the main thread")
            synth.write(spec.makeUtterance(), toBufferCallback: callback)
        }
    }

    func stop() {
        queue.async { self.synthesizer?.stopSpeaking(at: .immediate) }
    }
}

/// What to say and how, as plain values (an utterance is built from it where it is used).
struct UtteranceSpec: Sendable {
    var text: String
    var language: DetectedLanguage
    var rate: Float

    /// A fresh utterance every time: AVSpeechSynthesizer raises a fatal exception
    /// ("AVSpeechUtterance shouldn't be enqueued twice") if one instance is reused.
    func makeUtterance() -> AVSpeechUtterance {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = VoiceCache.shared.voice(for: language)
        let base: Float = AVSpeechUtteranceDefaultSpeechRate
        let scaled: Float = base * (language == .korean ? 1.0 : 0.96) * rate
        utterance.rate = max(AVSpeechUtteranceMinimumSpeechRate, min(AVSpeechUtteranceMaximumSpeechRate, scaled))
        utterance.pitchMultiplier = language == .korean ? 0.92 : 0.9
        utterance.prefersAssistiveTechnologySettings = false
        return utterance
    }
}

/// State of one `AVSpeechSynthesizer.write` rendering, shared with its background callback.
/// Guarantees the continuation is resumed exactly once (end marker, cancel or timeout).
private final class RenderState: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Bool, Never>?
    private var gotAudio = false
    private var done = false

    init(_ continuation: CheckedContinuation<Bool, Never>) { self.continuation = continuation }

    var isDone: Bool { lock.lock(); defer { lock.unlock() }; return done }

    func markAudio() { lock.lock(); gotAudio = true; lock.unlock() }

    func finish() {
        lock.lock()
        guard !done, let c = continuation else { lock.unlock(); return }
        done = true
        continuation = nil
        let result = gotAudio
        lock.unlock()
        c.resume(returning: result)
    }
}

/// Speaks Kyora's replies.
///
/// - English: **Kokoro-82M** British woman's neural voice (Emma by default);
///   until the model is installed, the best installed en-GB female system voice.
/// - Korean: the best installed ko-KR female system voice, formal register.
/// - Every spoken sentence gets Kyora's texture (`VoiceFX`): a light metallic shimmer and a
///   soft echo, so the voice sounds synthetic while every word stays clear.
///
/// All audio is routed through `AudioEngineHub` (echo-cancelled), sentence by
/// sentence, so speech starts quickly while the language model is still
/// generating and can be cut off instantly (barge-in).
@MainActor
final class SpeechOutputService: NSObject, AVSpeechSynthesizerDelegate {
    var muted = false
    var englishVoice = KokoroEngine.defaultVoice
    /// Kyora's robotic echo texture on every spoken sentence (`.clean` turns it off).
    var texture: VoiceFX.Settings = .kyora
    /// Multiplier from the cerebellum / user preference.
    var rate: Float = 1
    private(set) var kokoroReady = false
    private(set) var isSpeaking = false {
        didSet {
            if oldValue && !isSpeaking { lastSpeechEnd = Date() }
            if oldValue != isSpeaking { onSpeakingChanged?(isSpeaking) }
        }
    }
    private var lastSpeechEnd = Date.distantPast
    var onSpeakingChanged: ((Bool) -> Void)?
    /// Text currently being spoken (used to reject our own echo during barge-in detection).
    private(set) var currentText = ""
    /// Sentences spoken recently (for rejecting our own voice picked up by the microphone).
    private var spokenHistory: [(text: String, time: Date)] = []

    /// Only for the rare fallback (rendering gave no audio): created on first use, so the main
    /// thread never connects to the speech service at launch or on every stop.
    private var directSynthesizer: AVSpeechSynthesizer?
    private var synthesizer: AVSpeechSynthesizer {
        if let existing = directSynthesizer { return existing }
        let made = AVSpeechSynthesizer()
        made.delegate = self
        directSynthesizer = made
        return made
    }
    /// Test switch (launch argument -JarvisForceDirectSpeech YES): always exercise the
    /// direct-synthesizer fallback after rendering, the path that used to crash.
    private let forceDirectSpeech = UserDefaults.standard.bool(forKey: "JarvisForceDirectSpeech")
    private var queue: [(text: String, language: DetectedLanguage)] = []
    private var pumping = false
    private var generation = 0
    private let token = PlaybackToken()
    private var streamBuffer = ""
    private var directSpeechContinuation: CheckedContinuation<Void, Never>?
    /// Identifies the direct-speech wait currently pending (0 = none), for its timeout.
    private var directSpeechTicket = 0

    override init() {
        super.init()
        VoiceCache.shared.refresh()
        AudioEngineHub.shared.onPlaybackDrained = { [weak self] in
            guard let self else { return }
            if self.queue.isEmpty && !self.pumping { self.isSpeaking = false; self.currentText = "" }
        }
    }

    func setKokoroReady(_ ready: Bool) { kokoroReady = ready }

    // MARK: Public API

    /// Speak a complete text.
    func speak(_ text: String, language: DetectedLanguage) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        for sentence in Self.sentences(clean) { queue.append((sentence, language)) }
        pump()
    }

    /// Streaming: append newly generated text; complete sentences are spoken immediately.
    func appendStream(_ delta: String, language: DetectedLanguage) {
        streamBuffer += delta
        var sentences = Self.sentences(streamBuffer)
        guard sentences.count > 1 || Self.endsSentence(streamBuffer) else { return }
        let tail = Self.endsSentence(streamBuffer) ? "" : (sentences.popLast() ?? "")
        for s in sentences { queue.append((s, language)) }
        streamBuffer = tail
        pump()
    }

    func finishStream(language: DetectedLanguage) {
        let rest = streamBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        streamBuffer = ""
        if !rest.isEmpty { queue.append((rest, language)) }
        pump()
    }

    /// Stop immediately and discard everything queued.
    func stop() {
        generation += 1
        token.advance()
        queue.removeAll()
        streamBuffer = ""
        directSynthesizer?.stopSpeaking(at: .immediate)
        SpeechRenderer.shared.stop()
        endDirectSpeech()
        AudioEngineHub.shared.stopPlayback()
        pumping = false
        isSpeaking = false
        currentText = ""
    }

    /// Is `heard` most likely Kyora's own voice (echo) rather than the user?
    /// True when most of its words were spoken by Kyora in the last few seconds.
    /// Seconds since Kyora last stopped speaking (very large if it never spoke).
    var secondsSinceSpeechEnded: Double { isSpeaking ? 0 : Date().timeIntervalSince(lastSpeechEnd) }

    /// What Kyora said in the last `seconds`, including the sentence it is saying now (for the voice gate).
    func recentSpokenText(within seconds: TimeInterval = 8) -> String {
        let now = Date()
        return (spokenHistory.filter { now.timeIntervalSince($0.time) < seconds }.map(\.text) + [currentText]).joined(separator: " ")
    }

    func isLikelyEcho(_ heard: String, within seconds: TimeInterval = 8) -> Bool {
        let now = Date()
        // Echo is only physically possible while (or just after) the speaker is playing.
        guard isSpeaking || now.timeIntervalSince(lastSpeechEnd) < 1.5 else { return false }
        let recent = spokenHistory.filter { now.timeIntervalSince($0.time) < seconds }.map(\.text).joined(separator: " ") + " " + currentText
        let spokenWords = Set(TextEncoder.tokens(recent))
        let heardWords = TextEncoder.tokens(heard)
        guard heardWords.count >= 2, !spokenWords.isEmpty else { return false }
        let overlap = heardWords.filter { spokenWords.contains($0) }.count
        return Double(overlap) / Double(heardWords.count) >= 0.7
    }

    // MARK: Pipeline

    private func pump() {
        guard !pumping else { return }
        guard !queue.isEmpty else { return }
        if muted { queue.removeAll(); return }
        pumping = true
        isSpeaking = true
        let gen = generation
        Task { [weak self] in
            await self?.drainQueue(gen)
        }
    }

    /// Speaks the queued sentences in order (a method, not one long Task closure: Swift
    /// Playground's type checker has a memory limit per expression).
    private func drainQueue(_ gen: Int) async {
        while gen == generation, !queue.isEmpty {
            let item = queue.removeFirst()
            currentText = item.text
            spokenHistory.append((item.text, Date()))
            if spokenHistory.count > 12 { spokenHistory.removeFirst(spokenHistory.count - 12) }
            if item.language == .english && kokoroReady {
                CrashLog.breadcrumb("speech: Kokoro synthesis")
                let voice: String = englishVoice
                let speed: Float = rate
                let samples: [Float] = (try? await KokoroEngine.shared.synthesize(item.text, voice: voice, speed: speed)) ?? []
                guard gen == generation else { break }
                if samples.isEmpty {
                    await speakWithSystemVoice(item.text, language: item.language, generation: gen)
                } else {
                    let sampleRate: Double = Double(KokoroEngine.sampleRate)
                    let shaped: [Float] = VoiceFX.apply(samples, sampleRate: sampleRate, settings: texture)
                    AudioEngineHub.shared.play(samples: shaped)
                }
            } else {
                await speakWithSystemVoice(item.text, language: item.language, generation: gen)
            }
        }
        if gen == generation {
            pumping = false
            if !AudioEngineHub.shared.isPlaying && queue.isEmpty { isSpeaking = false }
        }
    }

    /// Render a system voice into buffers routed through the shared audio engine (all of it on
    /// the speech queue); if that yields no audio, let the synthesizer speak directly.
    private func speakWithSystemVoice(_ text: String, language: DetectedLanguage, generation gen: Int) async {
        CrashLog.breadcrumb("speech: system voice render")
        let spec = UtteranceSpec(text: text, language: language, rate: rate)
        let rendered = await renderThroughEngine(spec, generation: gen, timeout: 4 + Double(text.count) * 0.12)
        guard !rendered || forceDirectSpeech, gen == generation else { return }
        CrashLog.breadcrumb("speech: direct synthesizer fallback")
        synthesizer.stopSpeaking(at: .immediate)
        let direct = spec.makeUtterance()
        let limit: Double = 5 + Double(text.count) * 0.1
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            directSpeechContinuation?.resume()
            directSpeechContinuation = c
            directSpeechTicket += 1
            let ticket = directSpeechTicket
            synthesizer.speak(direct)
            // Never wait forever for a delegate callback that may not come.
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(limit * 1_000_000_000))
                self?.endDirectSpeech(ticket: ticket)
            }
        }
    }

    /// Resume the pending direct-speech wait (delegate callback, stop, or timeout).
    private func endDirectSpeech(ticket: Int? = nil) {
        if let ticket, ticket != directSpeechTicket { return }
        guard let c = directSpeechContinuation else { return }
        directSpeechContinuation = nil
        if ticket != nil { synthesizer.stopSpeaking(at: .word) }
        c.resume()
    }

    private func renderThroughEngine(_ spec: UtteranceSpec, generation gen: Int, timeout: TimeInterval) async -> Bool {
        let token = self.token
        // One texture processor per utterance: the pieces arrive in order on the renderer's queue.
        let fx = VoiceFX(sampleRate: AudioEngineHub.shared.playbackFormat.sampleRate, settings: texture)
        return await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            let state = RenderState(c)
            // Explicitly @Sendable: runs on the renderer's queue, never on the main actor.
            SpeechRenderer.shared.render(spec) { @Sendable (buffer: AVAudioBuffer) in
                guard !state.isDone, let pcm = buffer as? AVAudioPCMBuffer else { return }
                if pcm.frameLength == 0 {
                    // End of utterance: the echo's tail, then done.
                    let tail: [Float] = fx.flush()
                    if token.value == gen && !tail.isEmpty { AudioEngineHub.shared.play(samples: tail) }
                    state.finish()
                    return
                }
                state.markAudio()
                if token.value == gen {
                    let samples: [Float] = AudioEngineHub.shared.playbackSamples(pcm)
                    if !samples.isEmpty { AudioEngineHub.shared.play(samples: fx.process(samples)) }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { state.finish() }
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.endDirectSpeech() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.endDirectSpeech() }
    }

    // MARK: Voices

    /// Best installed female voice for the language, from `VoiceCache` (never scans on the main
    /// thread once the launch-time scan has finished).
    static func bestVoice(for language: DetectedLanguage) -> AVSpeechSynthesisVoice? {
        // On the main thread only the cached choice (a scan there froze the screen).
        if Thread.isMainThread { return VoiceCache.shared.cachedVoice(for: language) }
        return VoiceCache.shared.voice(for: language)
    }

    /// Scan the installed voices and pick the best female one (premium > enhanced > default).
    /// Slow — `speechVoices()` reads every installed voice asset — so `VoiceCache` runs it in the
    /// background.
    nonisolated static func chooseVoice(for language: DetectedLanguage) -> AVSpeechSynthesisVoice? {
        let code = language == .korean ? "ko-KR" : "en-GB"
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == code }
        func score(_ v: AVSpeechSynthesisVoice) -> Int {
            var s = 0
            switch v.quality {
            case .premium: s += 30
            case .enhanced: s += 20
            default: s += 10
            }
            if v.gender == .female { s += 25 }
            if language == .english && ["Serena", "Kate", "Stephanie", "Martha"].contains(where: { v.name.contains($0) }) { s += 6 }
            if language == .korean && ["Yuna", "Suhyun"].contains(where: { v.name.contains($0) }) { s += 6 }
            if v.voiceTraits.contains(.isNoveltyVoice) { s -= 100 }
            return s
        }
        return voices.max { score($0) < score($1) } ?? AVSpeechSynthesisVoice(language: code)
    }

    /// Names of the installed system voices (for Settings / diagnostics).
    static func voiceSummary(for language: DetectedLanguage) -> String {
        guard let v = bestVoice(for: language) else { return "—" }
        let q: String
        switch v.quality {
        case .premium: q = "Premium"
        case .enhanced: q = "Enhanced"
        default: q = "Default"
        }
        return "\(v.name) (\(q))"
    }

    // MARK: Sentence segmentation

    static func endsSentence(_ s: String) -> Bool {
        guard let last = s.trimmingCharacters(in: .whitespaces).last else { return false }
        return ".!?。…\n".contains(last)
    }

    static func sentences(_ text: String) -> [String] {
        var out: [String] = []
        var current = ""
        let chars = Array(text)
        for (i, ch) in chars.enumerated() {
            current.append(ch)
            let isEnd = ".!?。…\n".contains(ch)
            if isEnd {
                let next = i + 1 < chars.count ? chars[i + 1] : " "
                if ch == ".", next.isNumber { continue }
                let s = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if s.count >= 2 { out.append(s); current = "" }
            }
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { out.append(tail) }
        return out
    }
}


/// The chosen system voices. `AVSpeechSynthesisVoice.speechVoices()` scans every installed voice
/// asset — up to seconds on a device — and used to run on the main thread for every sentence
/// Kyora spoke (and on every redraw of Settings), freezing typing and taps while it talked.
/// Now it runs in the background at launch and every few minutes after (new voices downloaded).
final class VoiceCache: @unchecked Sendable {
    static let shared = VoiceCache()

    private let lock = NSLock()
    private var voices: [DetectedLanguage: AVSpeechSynthesisVoice] = [:]
    private var updated = Date.distantPast
    private var refreshing = false

    /// The cached voice; scans synchronously only if asked before the first scan finished.
    func voice(for language: DetectedLanguage) -> AVSpeechSynthesisVoice? {
        lock.lock()
        let cached = voices[language]
        let stale: Bool = Date().timeIntervalSince(updated) > 300
        lock.unlock()
        if stale { refresh() }
        if let cached { return cached }
        let chosen = SpeechOutputService.chooseVoice(for: language)
        lock.lock()
        if let chosen, voices[language] == nil { voices[language] = chosen }
        lock.unlock()
        return chosen
    }

    /// The cached voice only (never scans): for status displays and the self-check.
    func cachedVoice(for language: DetectedLanguage) -> AVSpeechSynthesisVoice? {
        lock.lock()
        defer { lock.unlock() }
        return voices[language]
    }

    /// Rescan the installed voices off the main thread.
    func refresh() {
        lock.lock()
        guard !refreshing else { lock.unlock(); return }
        refreshing = true
        lock.unlock()
        DispatchQueue.global(qos: .utility).async {
            let began = Date()
            let english = SpeechOutputService.chooseVoice(for: .english)
            let korean = SpeechOutputService.chooseVoice(for: .korean)
            self.lock.lock()
            if let english { self.voices[.english] = english }
            if let korean { self.voices[.korean] = korean }
            self.updated = Date()
            self.refreshing = false
            self.lock.unlock()
            let secs = String(format: "%.2f", Date().timeIntervalSince(began))
            Log.voice.info("System voices scanned in \(secs, privacy: .public)s (off the main thread)")
        }
    }
}
