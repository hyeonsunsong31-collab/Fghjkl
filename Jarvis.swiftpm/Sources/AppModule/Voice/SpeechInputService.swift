import KyoraCore
import AVFoundation
import Speech
import os

enum LanguageMode: String, Codable, CaseIterable {
    case auto, korean, english
}

/// Buffers handed to a background feeding thread (CI only).
private final class TestAudioFeed: @unchecked Sendable {
    let buffers: [AVAudioPCMBuffer]
    init(_ buffers: [AVAudioPCMBuffer]) { self.buffers = buffers }
}

/// Thread-safe bridge between the realtime audio tap and the recognisers. It also
/// keeps simple health figures of the microphone signal for the service's watchdog.
private final class AudioRouter: @unchecked Sendable {
    struct Health {
        var sinceLastBuffer: Double
        var sinceLastSound: Double
        var buffers: Int
        var speaking: Bool
    }

    private let lock = NSLock()
    private var requests: [DetectedLanguage: RecognitionAudioSink] = [:]
    private var vad = VoiceActivityDetector()
    private var lastMeterTime: Double = 0
    private var lastBufferTime: Double = 0
    private var lastSoundTime: Double = 0
    private var buffers = 0
    /// The last seconds of microphone audio, so each utterance's voice can be measured once it ends.
    private var ring: [Float] = []
    private var ringRate: Double = 0
    private var ringWrite = 0
    private var written = 0
    private var speechStart: Int?
    private let analysisQueue = DispatchQueue(label: "jarvis.voice-signature", qos: .utility)
    var onVAD: ((VoiceActivityDetector.Event) -> Void)?
    var onLevel: ((Float) -> Void)?
    /// The voice of an utterance that just ended (main thread).
    var onVoice: ((VoiceFeatures) -> Void)?

    func setRequest(_ request: RecognitionAudioSink?, for language: DetectedLanguage) {
        lock.lock(); requests[language] = request; lock.unlock()
    }

    func clearRequests() {
        lock.lock(); requests.removeAll(); lock.unlock()
    }

    func resetHealth() {
        let now = CFAbsoluteTimeGetCurrent()
        lock.lock(); lastBufferTime = now; lastSoundTime = now; buffers = 0; lock.unlock()
    }

    func health() -> Health {
        let now = CFAbsoluteTimeGetCurrent()
        lock.lock(); defer { lock.unlock() }
        return Health(sinceLastBuffer: now - lastBufferTime, sinceLastSound: now - lastSoundTime,
                      buffers: buffers, speaking: vad.isSpeaking)
    }

    func handle(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        let current = Array(requests.values)
        lock.unlock()
        for r in current { r.append(buffer) }

        guard let data = buffer.floatChannelData else { return }
        let n = Int(buffer.frameLength)
        guard n > 0 else { return }
        let samples = UnsafeBufferPointer(start: data[0], count: n)
        let level = VoiceActivityDetector.level(samples)
        var peak: Float = 0
        for s in samples { peak = max(peak, abs(s)) }
        let rate: Double = buffer.format.sampleRate
        let duration = Double(n) / max(1, rate)
        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        lastBufferTime = now
        // Exact digital silence (all zeros) means the microphone path is broken, not a quiet room.
        if peak > 0 { lastSoundTime = now }
        buffers += 1
        record(samples, rate: rate)
        let event = vad.process(levelDB: level, duration: duration)
        var segment: [Float] = []
        if let event {
            switch event {
            case .speechStarted:
                // The detector needs a few blocks to be sure: start a little earlier.
                speechStart = max(0, written - Int(0.6 * rate))
            case .speechEnded:
                if let start = speechStart { segment = recorded(from: start) }
                speechStart = nil
            }
        }
        let meter = vad.meter
        let sendMeter = now - lastMeterTime > 0.05
        if sendMeter { lastMeterTime = now }
        lock.unlock()
        if let event { DispatchQueue.main.async { self.onVAD?(event) } }
        if sendMeter { DispatchQueue.main.async { self.onLevel?(meter) } }
        if segment.count > Int(rate * 0.5) { analyse(segment, rate: rate) }
    }

    /// Keep the samples in the ring (lock held).
    private func record(_ samples: UnsafeBufferPointer<Float>, rate: Double) {
        if ringRate != rate || ring.isEmpty {
            ringRate = rate
            ring = [Float](repeating: 0, count: max(1, Int(rate * 10)))
            ringWrite = 0
            written = 0
            speechStart = nil
        }
        let capacity = ring.count
        ring.withUnsafeMutableBufferPointer { dst in
            for s in samples {
                dst[ringWrite] = s
                ringWrite += 1
                if ringWrite == capacity { ringWrite = 0 }
            }
        }
        written += samples.count
    }

    /// The samples since absolute position `start`, at most 8 s (lock held).
    private func recorded(from start: Int) -> [Float] {
        let capacity = ring.count
        let available: Int = min(written - start, capacity, Int(ringRate * 8))
        guard available > 0 else { return [] }
        var out = [Float](repeating: 0, count: available)
        var read = (ringWrite - available + capacity) % capacity
        ring.withUnsafeBufferPointer { src in
            for i in 0..<available {
                out[i] = src[read]
                read += 1
                if read == capacity { read = 0 }
            }
        }
        return out
    }

    /// Measure the utterance's voice off the audio thread, then report it on the main thread.
    private func analyse(_ segment: [Float], rate: Double) {
        analysisQueue.async {
            let samples = VoiceAnalyzer.resample(segment, from: rate)
            guard let features = VoiceAnalyzer.features(samples) else { return }
            DispatchQueue.main.async { self.onVoice?(features) }
        }
    }
}

/// A recognition error reduced to plain values (safe to pass between threads and to log).
private struct SpeechFailure {
    let domain: String
    let code: Int
    let message: String

    init(_ error: Error) {
        let ns = error as NSError
        domain = ns.domain
        code = ns.code
        message = ns.localizedDescription
    }

    init(domain: String, code: Int, message: String) {
        self.domain = domain
        self.code = code
        self.message = message
    }

    /// "No speech detected": the normal end of a session that heard silence.
    var isNoSpeech: Bool { domain == "kAFAssistantErrorDomain" && code == 1110 }
    var summary: String { "\(domain) \(code)" }
}

/// On-device speech recognition for Korean and English **at the same time**.
///
/// Both recognisers hear the same audio; the language whose hypothesis is more
/// confident wins, so input/output language switches automatically
/// (requirements 2 & 25). In wake-only mode it scans partial transcripts for
/// "wake up Kyora"; in conversation mode an energy VAD endpoints utterances and
/// reports speech onsets so Kyora can be interrupted (requirement 13).
///
/// Reliability rules (every launch must listen, not just some):
/// - `start()` is idempotent and retries the microphone with back-off when iOS
///   refuses the audio session (common right after launch inside Swift Playground);
/// - each language's recogniser is restarted **on its own**: one ending never
///   cuts off the other, and a normal "no speech" ending restarts at once;
/// - only quick, real failures back off (per language). Repeated ones switch that
///   language to server recognition, and if the two recognisers turn out to cancel
///   each other on this device, Kyora listens with one language at a time;
/// - a watchdog restarts the audio input when the microphone stops delivering
///   audio, and turns echo cancellation off when it delivers only digital silence.
@MainActor
final class SpeechInputService {
    enum ListeningMode { case wakeOnly, conversation }

    struct Hypothesis {
        var text: String
        var confidence: Double
        var isFinal: Bool
    }

    private final class Session: @unchecked Sendable {
        let language: DetectedLanguage
        /// Classic recogniser (SFSpeechRecognizer) …
        let request: SFSpeechAudioBufferRecognitionRequest?
        /// … or iOS 26's SpeechAnalyzer.
        let analyzer: AnalyzerSession?
        let onDevice: Bool
        var task: SFSpeechRecognitionTask?
        var latest: Hypothesis?
        var ended = false
        let started = Date()
        init(language: DetectedLanguage, request: SFSpeechAudioBufferRecognitionRequest?, analyzer: AnalyzerSession? = nil, onDevice: Bool) {
            self.language = language
            self.request = request
            self.analyzer = analyzer
            self.onDevice = onDevice
        }
        func endAudio() {
            request?.endAudio()
            analyzer?.endAudio()
        }
        func cancel() {
            task?.cancel()
            analyzer?.cancel()
        }
    }

    /// Which recogniser turns speech into words.
    enum Engine: String {
        /// SFSpeechRecognizer: Korean and English side by side.
        case classic
        /// iOS 26 SpeechAnalyzer: one language at a time; used when the classic one is unavailable
        /// or keeps failing on this device (or when chosen in the input check).
        case analyzer
    }

    /// Per-language recovery state.
    private struct LanguageHealth {
        var quickFailures = 0
        var useServer = false
        var disabledUntil = Date.distantPast
    }

    /// What the microphone side is doing, for the on-screen status.
    enum State: Equatable {
        case off, starting, listening, denied
        case failed(String)
    }

    var onPartial: ((String) -> Void)?
    var onUtterance: ((String, DetectedLanguage, Double) -> Void)?
    var onState: ((State) -> Void)?
    /// Push-to-talk ended without any recognised words.
    var onNothingHeard: (() -> Void)?
    private(set) var state: State = .off { didSet { if oldValue != state { onState?(state) } } }
    /// The user holds the talk button: no automatic endpointing, everything heard is delivered on release.
    private(set) var pushToTalkActive = false
    private var deliveredDuringPushToTalk = false
    /// Released, final words still being delivered (they still count as push-to-talk).
    private var releasingPushToTalk = false
    private var nameCommandTask: Task<Void, Never>?
    private var nameCommandText = ""
    var onWake: ((WakeWordMatcher.Match) -> Void)?
    var onSpeechActivity: ((Bool) -> Void)?
    /// The voice of each utterance (pitch and spectrum), for telling the user's voice from others.
    var onVoice: ((VoiceFeatures) -> Void)?
    var onLevel: ((Float) -> Void)?
    var onError: ((String) -> Void)?
    /// One line for the input check (what the recogniser is doing; never the user's words).
    var onDiagnostic: ((String) -> Void)?

    /// The recogniser in use, and what the user chose ("auto", "classic", "analyzer").
    private(set) var engine: Engine = .classic
    static let engineKey = "JarvisRecogniser"
    private var engineChoice: String { UserDefaults.standard.string(forKey: Self.engineKey) ?? "auto" }
    private var automaticSwitches = 0
    private var unavailableSince: [DetectedLanguage: Date] = [:]
    private var analyzerFailures = 0
    /// SpeechAnalyzer lacked the preferred language once and listens in the other one (once only).
    private var analyzerSwitchedLanguage = false
    /// Speech onsets the level detector found, and when listening (re)started: speech that is
    /// heard as sound but never becomes words means the recogniser is not working.
    private var speechOnsets = 0
    private var listeningSince = Date()
    /// `supportsOnDeviceRecognition` per language. Reading it asks the speech service
    /// synchronously (CI caught it holding the main thread for 1.6 s, on every new session), so it
    /// is read once per launch and kept.
    private var onDeviceSupport: [DetectedLanguage: Bool] = [:]

    var mode: ListeningMode = .wakeOnly { didSet { if oldValue != mode && isRunning { restartAll() } } }
    var languageMode: LanguageMode = .auto { didSet { if oldValue != languageMode && isRunning { restartAll() } } }
    var preferredLanguage: DetectedLanguage = SpeechInputService.deviceLanguage()

    /// Korean when the device's first language is Korean (statements, not one expression: Swift
    /// Playground's type-checker memory limit).
    nonisolated static func deviceLanguage() -> DetectedLanguage {
        guard let first = Locale.preferredLanguages.first, first.hasPrefix("ko") else { return .english }
        return .korean
    }
    var contextualStrings: [String] = ["Kyora", "쿄라", "wake up Kyora", "hologram", "torus", "3D"]

    private(set) var isRunning = false
    private(set) var isAuthorized = false
    private var starting = false
    private var wantsRunning = false
    private let recognizers: [DetectedLanguage: SFSpeechRecognizer]
    private var sessions: [DetectedLanguage: Session] = [:]
    private var health: [DetectedLanguage: LanguageHealth] = [:]
    private var pendingBegins: [DetectedLanguage: Task<Void, Never>] = [:]
    /// Set when the two recognisers turn out to cancel each other on this device.
    private(set) var oneLanguageAtATime = false
    private var conflictStrikes: [Date] = []
    private var engineRecoveries: [Date] = []
    private var recoveringAudio = false
    private let router = AudioRouter()
    private let wakeMatcher = WakeWordMatcher()
    private var finalizing = false
    private var finalizeDeadline: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    /// Second endpoint: the words stopped changing (a short "네" / "yes", or a level detector
    /// kept busy by background sound).
    private var stabilityTask: Task<Void, Never>?
    private var lastPartial = ""
    /// Any words recognised since launch (then the microphone path demonstrably works).
    private var heardAnything = false

    init() {
        var r: [DetectedLanguage: SFSpeechRecognizer] = [:]
        if let en = SFSpeechRecognizer(locale: Locale(identifier: "en-GB")) { r[.english] = en }
        if let ko = SFSpeechRecognizer(locale: Locale(identifier: "ko-KR")) { r[.korean] = ko }
        recognizers = r
        if UserDefaults.standard.string(forKey: Self.engineKey) == "analyzer" && AnalyzerSupport.deviceSupported { engine = .analyzer }
        router.onVAD = { [weak self] event in self?.handleVAD(event) }
        router.onLevel = { [weak self] level in self?.onLevel?(level) }
        router.onVoice = { [weak self] features in self?.onVoice?(features) }
    }

    // MARK: Permissions

    /// Microphone and speech recognition are both allowed already (asking would show nothing).
    static var permissionsGranted: Bool {
        SFSpeechRecognizer.authorizationStatus() == .authorized && AVAudioApplication.shared.recordPermission == .granted
    }

    /// `start()` is under way (asking for permission or starting the microphone).
    var isStarting: Bool { starting }

    func requestAuthorization() async -> Bool {
        let speech = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { status in c.resume(returning: status == .authorized) }
        }
        let mic = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            AVAudioApplication.requestRecordPermission { granted in c.resume(returning: granted) }
        }
        isAuthorized = speech && mic
        if !isAuthorized {
            Log.voice.error("Permissions: speech=\(speech, privacy: .public) microphone=\(mic, privacy: .public)")
        }
        return isAuthorized
    }

    // MARK: Lifecycle

    /// Start listening. Idempotent: any number of calls from anywhere start it once.
    func start() async {
        wantsRunning = true
        guard !isRunning, !starting else { return }
        starting = true
        defer { starting = false }
        state = .starting
        if !isAuthorized { _ = await requestAuthorization() }
        guard wantsRunning else { state = .off; return }
        if !isAuthorized {
            let micAllowed: Bool = AVAudioApplication.shared.recordPermission == .granted
            // Without the speech permission the classic recogniser cannot run; SpeechAnalyzer may.
            if micAllowed && AnalyzerSupport.deviceSupported && engineChoice != "classic" {
                if engine != .analyzer {
                    engine = .analyzer
                    onDiagnostic?("Speech permission is off: trying SpeechAnalyzer")
                }
            } else {
                state = .denied
                onDiagnostic?("Permission missing: microphone=\(micAllowed) speech=\(SFSpeechRecognizer.authorizationStatus() == .authorized)")
                onError?("음성 인식·마이크 권한이 꺼져 있습니다 (설정 › Swift Playground) · Speech or microphone permission denied")
                return
            }
        }
        let hub = AudioEngineHub.shared
        let router = self.router
        // @Sendable: called on the realtime audio thread, so it must not inherit main-actor isolation.
        hub.onInputBuffer = { @Sendable (buffer: AVAudioPCMBuffer) in router.handle(buffer) }
        var attempt = 0
        while true {
            CrashLog.breadcrumb("audio: starting microphone")
            do {
                // Runs on the audio queue: voice processing takes seconds to start and must never
                // block the main thread (typing, taps and speech callbacks all live there).
                try await hub.start(captureMicrophone: true)
                break
            } catch {
                attempt += 1
                let reason = error.localizedDescription
                Log.voice.error("Microphone start failed (attempt \(attempt, privacy: .public)): \(reason, privacy: .public)")
                if AudioEngineHub.voiceProcessingPreferred {
                    // Echo cancellation is the usual reason the engine refuses to start: go without it.
                    AudioEngineHub.voiceProcessingPreferred = false
                    Log.voice.error("Microphone: retrying without echo cancellation")
                }
                if attempt >= 6 {
                    state = .failed(reason)
                    onError?("마이크를 시작하지 못했습니다 · Microphone unavailable: \(reason)")
                    return
                }
                // iOS often refuses the audio session for a moment right after launch: try again.
                let delay: Double = 0.6 * pow(2, Double(attempt - 1))
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                guard wantsRunning else { return }
            }
        }
        guard wantsRunning else {
            hub.setMicrophoneCapture(false)
            state = .off
            return
        }
        if onDeviceSupport.isEmpty { await loadOnDeviceSupport() }
        guard wantsRunning else {
            hub.setMicrophoneCapture(false)
            state = .off
            return
        }
        isRunning = true
        state = .listening
        router.resetHealth()
        speechOnsets = 0
        listeningSince = Date()
        let languages: String = wantedLanguages.map { $0.rawValue }.joined(separator: "+")
        let engineName: String = engine.rawValue
        Log.voice.info("Listening started (\(languages, privacy: .public), \(engineName, privacy: .public))")
        onDiagnostic?("Listening started: \(languages), recogniser \(engineName)")
        CrashLog.breadcrumb("speech: starting recognizers")
        beginAll()
        startWatchdog()
        CrashLog.breadcrumb("speech: listening")
    }

    /// Read each recogniser's on-device support once per launch (it asks the speech service, so it
    /// is not read again for every new session). Read on the main thread, where the recognisers
    /// live: the Speech framework is not documented as safe to use from other threads.
    private func loadOnDeviceSupport() async {
        var found: [DetectedLanguage: Bool] = [:]
        for (language, recognizer) in recognizers {
            CrashLog.breadcrumb("speech: on-device support " + language.rawValue)
            found[language] = recognizer.supportsOnDeviceRecognition
            await Task.yield()
        }
        onDeviceSupport = found
        let summary: String = found.keys.sorted { $0.rawValue < $1.rawValue }.map { "\($0.rawValue)=\(found[$0] == true)" }.joined(separator: " ")
        Log.voice.info("On-device recognition: \(summary, privacy: .public)")
        onDiagnostic?("On-device recognition: " + summary)
    }

    /// Make sure Kyora is listening (start it, or with `restart` begin recognition afresh).
    func ensureListening(restart: Bool = false) {
        guard isRunning else {
            Task { await start() }
            return
        }
        if !AudioEngineHub.shared.isCapturing {
            recoverAudio(reason: "microphone capture was off")
        } else if restart {
            restartAll()
        }
    }

    func stop() {
        wantsRunning = false
        isRunning = false
        pushToTalkActive = false
        releasingPushToTalk = false
        nameCommandTask?.cancel()
        state = .off
        watchdog?.cancel()
        finalizeDeadline?.cancel()
        finalizing = false
        cancelAll()
        AudioEngineHub.shared.setMicrophoneCapture(false)
    }

    /// The user typed or spoke in `language`: listen for it first.
    func noteLanguage(_ language: DetectedLanguage) {
        guard language != preferredLanguage else { return }
        preferredLanguage = language
        if isRunning && oneLanguageAtATime && languageMode == .auto && !finalizing { restartAll() }
    }

    // MARK: Sessions

    private static func other(_ language: DetectedLanguage) -> DetectedLanguage {
        language == .korean ? .english : .korean
    }

    /// Languages to listen for right now.
    private var wantedLanguages: [DetectedLanguage] {
        var list: [DetectedLanguage]
        // SpeechAnalyzer gives no confidence to choose between two languages: one at a time.
        let single: Bool = oneLanguageAtATime || engine == .analyzer
        switch languageMode {
        case .english:
            list = [.english]
        case .korean:
            // While asleep also catch the English wake phrase, unless only one recogniser can run.
            list = (mode == .wakeOnly && !single) ? [.korean, .english] : [.korean]
        case .auto:
            list = single ? [preferredLanguage] : [preferredLanguage, Self.other(preferredLanguage)]
        }
        if engine == .classic { list = list.filter { recognizers[$0] != nil } }
        let now = Date()
        let enabled = list.filter { (health[$0]?.disabledUntil ?? .distantPast) <= now }
        return enabled.isEmpty ? Array(list.prefix(1)) : enabled
    }

    private func beginAll() {
        guard isRunning else { return }
        finalizing = false
        for language in wantedLanguages where sessions[language] == nil { begin(language) }
    }

    private func begin(_ language: DetectedLanguage) {
        pendingBegins[language]?.cancel()
        pendingBegins[language] = nil
        guard isRunning, !finalizing, sessions[language] == nil else { return }
        if engine == .analyzer {
            beginAnalyzer(language)
            return
        }
        guard let recognizer = recognizers[language] else { return }
        guard recognizer.isAvailable else {
            // Unavailable (Dictation off, no speech model and no network…): never wait silently.
            let since: Date = unavailableSince[language] ?? Date()
            unavailableSince[language] = since
            let waited: Double = Date().timeIntervalSince(since)
            if waited > 4 {
                unavailableSince[language] = Date()
                classicUnavailable(language, waited: waited)
                // Switched to SpeechAnalyzer: its sessions are already on their way.
                if engine != .classic { return }
            }
            scheduleBegin(language, after: 1.5)
            return
        }
        unavailableSince[language] = nil
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        let useServer: Bool = health[language]?.useServer ?? false
        let onDevice: Bool = (onDeviceSupport[language] ?? false) && !useServer
        request.requiresOnDeviceRecognition = onDevice
        request.addsPunctuation = true
        request.taskHint = .dictation
        request.contextualStrings = contextualStrings
        let session = Session(language: language, request: request, onDevice: onDevice)
        sessions[language] = session
        router.setRequest(request, for: language)
        // @Sendable: the Speech framework calls this on its own queue.
        session.task = recognizer.recognitionTask(with: request) { @Sendable [weak self] (result: SFSpeechRecognitionResult?, error: Error?) in
            let hypothesis: Hypothesis? = result.map { (r: SFSpeechRecognitionResult) -> Hypothesis in
                let segments = r.bestTranscription.segments
                var total: Double = 0
                for segment in segments { total += Double(segment.confidence) }
                let confidence: Double = segments.isEmpty ? 0 : total / Double(segments.count)
                return Hypothesis(text: r.bestTranscription.formattedString, confidence: confidence, isFinal: r.isFinal)
            }
            let failure: SpeechFailure? = error.map { SpeechFailure($0) }
            DispatchQueue.main.async {
                self?.handle(hypothesis, failure: failure, session: session)
            }
        }
    }

    private func scheduleBegin(_ language: DetectedLanguage, after seconds: Double) {
        pendingBegins[language]?.cancel()
        pendingBegins[language] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.pendingBegins[language] = nil
            self.begin(language)
        }
    }

    /// Stop one language's session (its callbacks are ignored from now on).
    private func end(_ language: DetectedLanguage) {
        guard let s = sessions.removeValue(forKey: language) else { return }
        router.setRequest(nil, for: language)
        s.endAudio()
        s.cancel()
    }

    /// A SpeechAnalyzer session for one utterance.
    private func beginAnalyzer(_ language: DetectedLanguage) {
        let analyzer = AnalyzerSession(language: language)
        let session = Session(language: language, request: nil, analyzer: analyzer, onDevice: true)
        sessions[language] = session
        router.setRequest(analyzer, for: language)
        analyzer.start(onUpdate: { [weak self] (text: String, isFinal: Bool) in
            let hypothesis = Hypothesis(text: text, confidence: 0.8, isFinal: isFinal)
            DispatchQueue.main.async {
                self?.handle(hypothesis, failure: nil, session: session)
            }
        }, onEnd: { [weak self] (problem: String?) in
            DispatchQueue.main.async {
                guard let self else { return }
                if let problem {
                    self.analyzerFailed(problem, session: session)
                } else if self.sessions[language] === session, !session.ended {
                    // Finished without a final result (nothing heard): a normal end.
                    self.handle(Hypothesis(text: "", confidence: 0, isFinal: true), failure: nil, session: session)
                }
            }
        })
    }

    /// The classic recogniser stayed unavailable: say so, and use SpeechAnalyzer if possible.
    private func classicUnavailable(_ language: DetectedLanguage, waited: Double) {
        let secs = Int(waited)
        Log.voice.error("Speech \(language.rawValue, privacy: .public): recogniser unavailable for \(secs, privacy: .public) s")
        onDiagnostic?("Classic recogniser \(language.rawValue) unavailable for \(secs) s")
        if switchToAnalyzer(reason: "the classic recogniser is unavailable") { return }
        onError?("음성 인식기를 쓸 수 없습니다. 설정 › 일반 › 키보드 › 받아쓰기를 켜 주십시오 · The speech recogniser is unavailable; please turn on Dictation (Settings › General › Keyboard).")
    }

    /// Automatic switch to SpeechAnalyzer (at most twice per launch, never against the user's choice).
    @discardableResult
    private func switchToAnalyzer(reason: String) -> Bool {
        guard engine == .classic, engineChoice != "classic", AnalyzerSupport.deviceSupported, automaticSwitches < 2 else { return false }
        automaticSwitches += 1
        engine = .analyzer
        analyzerFailures = 0
        Log.voice.error("Switching to SpeechAnalyzer: \(reason, privacy: .public)")
        onDiagnostic?("Switched to SpeechAnalyzer: " + reason)
        restartAll()
        return true
    }

    /// A SpeechAnalyzer session failed.
    private func analyzerFailed(_ problem: String, session: Session) {
        guard sessions[session.language] === session else { return }
        analyzerFailures += 1
        Log.voice.error("SpeechAnalyzer failed: \(problem, privacy: .public)")
        onDiagnostic?("SpeechAnalyzer problem: " + problem)
        // A language it cannot do (in automatic mode): listen in the other one rather than not at all.
        if problem.contains("does not support"), languageMode == .auto, session.language == preferredLanguage, !analyzerSwitchedLanguage {
            analyzerSwitchedLanguage = true
            preferredLanguage = Self.other(session.language)
            onDiagnostic?("SpeechAnalyzer: listening in \(preferredLanguage.rawValue) instead")
            restartAll()
            return
        }
        if analyzerFailures >= 3 && engineChoice != "analyzer" && automaticSwitches < 3 && SFSpeechRecognizer.authorizationStatus() == .authorized {
            // Back to the classic recogniser (it may have become available again).
            automaticSwitches += 1
            engine = .classic
            onDiagnostic?("Back to the classic recogniser")
            restartAll()
            return
        }
        if analyzerFailures == 3 {
            state = .failed("SpeechAnalyzer")
            onError?("음성 인식이 계속 실패합니다: \(problem) · Speech recognition keeps failing: \(problem)")
        }
        sessionEnded(session, failure: SpeechFailure(domain: "SpeechAnalyzer", code: analyzerFailures, message: problem))
    }

    /// The input check's "switch recogniser": the other engine, remembered from now on.
    func switchEngine() {
        let next: Engine = engine == .classic ? .analyzer : .classic
        if next == .analyzer && !AnalyzerSupport.deviceSupported {
            onDiagnostic?("SpeechAnalyzer is not available on this device")
            onError?("이 기기에서는 SpeechAnalyzer를 쓸 수 없습니다 · SpeechAnalyzer is not available on this device.")
            return
        }
        engine = next
        analyzerFailures = 0
        UserDefaults.standard.set(next.rawValue, forKey: Self.engineKey)
        onDiagnostic?("Recogniser switched by hand: " + next.rawValue)
        if isRunning { restartAll() } else { Task { await start() } }
    }

    /// The recogniser, for the input check.
    var diagnosticsSummary: String {
        var parts: [String] = [engine == .classic ? "classic (SFSpeechRecognizer)" : "SpeechAnalyzer (iOS 26)"]
        if engine == .classic {
            let available: String = recognizers.keys.sorted { $0.rawValue < $1.rawValue }
                .map { "\($0.rawValue)=\(recognizers[$0]?.isAvailable == true ? "ok" : "UNAVAILABLE")" }
                .joined(separator: " ")
            parts.append(available)
        } else {
            parts.append(AnalyzerSupport.deviceSupported ? "device ok" : "device NOT supported")
            parts.append(AnalyzerSupport.status)
        }
        let active: String = sessions.keys.map { $0.rawValue }.sorted().joined(separator: "+")
        parts.append("sessions: " + (active.isEmpty ? "none" : active))
        if oneLanguageAtATime { parts.append("one language at a time") }
        parts.append("choice: " + engineChoice)
        return parts.joined(separator: " · ")
    }

    /// The microphone signal, for the input check.
    var microphoneSummary: String {
        let h = router.health()
        let hub = AudioEngineHub.shared
        var parts: [String] = [hub.isCapturing ? "capturing" : (hub.isRunning ? "engine on, mic tap OFF" : "engine OFF")]
        parts.append("\(h.buffers) buffers")
        parts.append(String(format: "last %.1f s ago", h.sinceLastBuffer))
        parts.append(String(format: "sound %.1f s ago", h.sinceLastSound))
        if h.speaking { parts.append("speech now") }
        if hub.voiceProcessingEnabled { parts.append("echo cancellation on") }
        parts.append("onsets \(speechOnsets)")
        return parts.joined(separator: " · ")
    }

    private func cancelAll() {
        stabilityTask?.cancel()
        lastPartial = ""
        for t in pendingBegins.values { t.cancel() }
        pendingBegins.removeAll()
        router.clearRequests()
        for s in sessions.values {
            s.endAudio()
            s.cancel()
        }
        sessions.removeAll()
    }

    /// Begin recognition afresh for every wanted language.
    func restartAll() {
        finalizeDeadline?.cancel()
        cancelAll()
        finalizing = false
        guard isRunning else { return }
        // A moment for the cancelled tasks to wind down before the new ones start.
        for language in wantedLanguages { scheduleBegin(language, after: 0.15) }
    }

    // MARK: Results

    private func handle(_ hypothesis: Hypothesis?, failure: SpeechFailure?, session: Session) {
        let language = session.language
        guard isRunning, sessions[language] === session else { return }
        if let h = hypothesis, !h.text.isEmpty {
            session.latest = h
            heardAnything = true
            health[language, default: LanguageHealth()].quickFailures = 0
        }
        let ended: Bool = failure != nil || hypothesis?.isFinal == true

        switch mode {
        case .wakeOnly:
            if let text = hypothesis?.text, let match = wakeMatcher.match(text) {
                Log.voice.info("Wake phrase heard (\(language.rawValue, privacy: .public))")
                acceptWake(match)
                return
            }
            // A command addressed by name ("Kyora, open YouTube", "쿄라 음악 틀어줘") also wakes Kyora,
            // once the words stop changing (or the recogniser finishes the sentence).
            if let text = hypothesis?.text, let named = wakeMatcher.matchNamePrefix(text) {
                if hypothesis?.isFinal == true {
                    Log.voice.info("Named command heard while asleep (\(language.rawValue, privacy: .public))")
                    acceptWake(named)
                    return
                }
                armNameCommand(text)
            }
            if ended { sessionEnded(session, failure: failure) }
        case .conversation:
            if finalizing {
                if ended { session.ended = true }
                let done: Bool = sessions.values.allSatisfy { $0.ended || $0.latest?.isFinal == true }
                if done { deliverUtterance() }
                return
            }
            if let best = bestHypothesis() {
                onPartial?(best.0)
                if best.0 != lastPartial {
                    lastPartial = best.0
                    armStabilityEndpoint()
                }
            }
            let heardText: Bool = !(session.latest?.text.isEmpty ?? true)
            if hypothesis?.isFinal == true && failure == nil && heardText {
                // The recogniser endpointed by itself (in push-to-talk too: the sentence is complete).
                finalize()
            } else if ended {
                sessionEnded(session, failure: failure)
            }
        }
    }

    private func acceptWake(_ match: WakeWordMatcher.Match) {
        nameCommandTask?.cancel()
        nameCommandText = ""
        cancelAll()
        onWake?(match)
        // `onWake` normally switches to conversation mode, which restarts recognition itself.
        if isRunning && sessions.isEmpty && pendingBegins.isEmpty {
            for l in wantedLanguages { scheduleBegin(l, after: 0.15) }
        }
    }

    private func armNameCommand(_ text: String) {
        guard text != nameCommandText else { return }
        nameCommandText = text
        nameCommandTask?.cancel()
        nameCommandTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_300_000_000)
            guard !Task.isCancelled, let self, self.mode == .wakeOnly, self.nameCommandText == text,
                  let named = self.wakeMatcher.matchNamePrefix(text) else { return }
            Log.voice.info("Named command heard while asleep (stable)")
            self.acceptWake(named)
        }
    }

    // MARK: Push to talk

    /// The talk button went down: listen afresh, without automatic endpointing.
    func beginPushToTalk() {
        pushToTalkActive = true
        deliveredDuringPushToTalk = false
        stabilityTask?.cancel()
        finalizeDeadline?.cancel()
        finalizing = false
        if mode != .conversation { mode = .conversation } else if isRunning { restartAll() }
        if !isRunning { Task { await start() } }
        Log.voice.info("Push to talk: listening")
    }

    /// The talk button came up: deliver what was heard (after a moment for the last word).
    func endPushToTalk() {
        guard pushToTalkActive else { return }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard let self, self.pushToTalkActive else { return }
            let heard: Bool = self.bestHypothesis() != nil
            if heard && !self.sessions.isEmpty {
                self.releasingPushToTalk = true
                if self.finalizing { return }   // already delivering; deliverUtterance ends push-to-talk
                self.finalize()
            } else {
                self.pushToTalkActive = false
                if !self.deliveredDuringPushToTalk && !self.finalizing {
                    Log.voice.info("Push to talk: nothing heard")
                    self.onNothingHeard?()
                    self.restartAll()
                }
            }
        }
    }

    // MARK: Automated tests

    /// Behave as if the recognisers had just heard `text` (CI has no microphone): the same wake,
    /// named-command and utterance paths as real recognition.
    func simulateHeard(_ text: String, language: DetectedLanguage) {
        Log.voice.info("Simulated speech (\(language.rawValue, privacy: .public))")
        switch mode {
        case .wakeOnly:
            if let match = wakeMatcher.match(text) ?? wakeMatcher.matchNamePrefix(text) { onWake?(match) }
        case .conversation:
            onPartial?(text)
            onUtterance?(text, language, 0.9)
        }
    }

    /// CI: listen to audio given to `feedTestAudio` instead of the microphone (the CI machine
    /// has none) — the real recognisers, endpointing, language choice and delivery. False when
    /// speech recognition is not authorised here.
    func startFeedOnly() async -> Bool {
        let status = SFSpeechRecognizer.authorizationStatus()
        let raw: Int = status.rawValue
        let available: String = recognizers.map { "\($0.key.rawValue)=\($0.value.isAvailable)" }.sorted().joined(separator: " ")
        let engineName: String = engine.rawValue
        let analyzerOK: Bool = AnalyzerSupport.deviceSupported
        Log.voice.info("Audio test: speech permission \(raw, privacy: .public), recognisers \(available, privacy: .public), engine \(engineName, privacy: .public), SpeechAnalyzer \(analyzerOK, privacy: .public)")
        if engine == .analyzer && !analyzerOK { return false }
        guard status == .authorized || engine == .analyzer else { return false }
        if onDeviceSupport.isEmpty { await loadOnDeviceSupport() }
        wantsRunning = true
        isRunning = true
        state = .listening
        router.resetHealth()
        beginAll()
        return true
    }

    /// CI: feed audio as if the microphone had heard it — from a background thread at real-time
    /// pace, like the microphone's own audio thread (never the main thread).
    func feedTestAudio(_ buffers: [AVAudioPCMBuffer]) async {
        let router = self.router
        let feed = TestAudioFeed(buffers)
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let start = Date()
                var due: Double = 0
                for buffer in feed.buffers {
                    router.handle(buffer)
                    due += Double(buffer.frameLength) / max(1, buffer.format.sampleRate)
                    let wait = due - Date().timeIntervalSince(start)
                    if wait > 0 { Thread.sleep(forTimeInterval: wait) }
                }
                c.resume()
            }
        }
    }

    /// CI: what the recognisers heard (test speech only, never the user's).
    var onTestHeard: ((String) -> Void)?

    /// A session ended on its own: restart that language only, backing off on real failures.
    private func sessionEnded(_ session: Session, failure: SpeechFailure?) {
        let language = session.language
        end(language)
        let lived: Double = Date().timeIntervalSince(session.started)
        let heardText: Bool = !(session.latest?.text.isEmpty ?? true)
        let quick: Bool = lived < 2 && !heardText && !(failure?.isNoSpeech ?? false)
        var h = health[language, default: LanguageHealth()]
        if quick {
            h.quickFailures += 1
            let what: String = failure?.summary ?? "ended"
            let secs = String(format: "%.1f", lived)
            let count: Int = h.quickFailures
            Log.voice.error("Speech \(language.rawValue, privacy: .public) stopped after \(secs, privacy: .public)s: \(what, privacy: .public) (x\(count, privacy: .public))")
            onDiagnostic?("Recognition \(language.rawValue) stopped after \(secs) s: \(what) (x\(count))")
            // A recogniser that dies right away while the other one runs: they may be cancelling each other.
            if !sessions.isEmpty { noteConflict() }
            if h.quickFailures >= 3 && session.onDevice && !h.useServer {
                h.useServer = true
                Log.voice.info("Speech \(language.rawValue, privacy: .public): trying server recognition")
            }
            if h.quickFailures >= 6 {
                if wantedLanguages.count > 1 {
                    h.disabledUntil = Date().addingTimeInterval(60)
                    h.quickFailures = 0
                    Log.voice.error("Speech \(language.rawValue, privacy: .public) paused for 60 s after repeated failures")
                } else if oneLanguageAtATime && languageMode == .auto {
                    // The only language we listen for keeps failing: try the other one.
                    h.quickFailures = 0
                    health[language] = h
                    preferredLanguage = Self.other(language)
                    Log.voice.error("Speech \(language.rawValue, privacy: .public) keeps failing; listening in the other language")
                    restartAll()
                    return
                }
            }
            if h.quickFailures == 4 { reportFailure(failure) }
        } else {
            h.quickFailures = 0
        }
        health[language] = h
        let delay: Double = h.quickFailures == 0 ? 0.1 : min(8, 0.4 * pow(2, Double(h.quickFailures - 1)))
        if isRunning && wantedLanguages.contains(language) { scheduleBegin(language, after: delay) }
    }

    /// Three quick failures with both recognisers running → listen with one language at a time.
    private func noteConflict() {
        guard !oneLanguageAtATime, languageMode != .english else { return }
        let now = Date()
        conflictStrikes = conflictStrikes.filter { now.timeIntervalSince($0) < 30 } + [now]
        guard conflictStrikes.count >= 3 else { return }
        oneLanguageAtATime = true
        conflictStrikes.removeAll()
        Log.voice.error("Two recognisers interfere on this device; listening in one language at a time")
        restartAll()
    }

    private func reportFailure(_ failure: SpeechFailure?) {
        let code: String = failure?.summary ?? "-"
        onDiagnostic?("Classic recogniser keeps failing: " + code)
        if engine == .classic && switchToAnalyzer(reason: "the classic recogniser keeps failing (\(code))") { return }
        state = .failed(code)
        onError?("음성 인식이 계속 실패합니다 (\(code)). 설정 › 일반 › 키보드 › 받아쓰기가 켜져 있는지 확인해 주십시오 · Speech recognition keeps failing; make sure Dictation is on.")
    }

    // MARK: Endpointing

    private func handleVAD(_ event: VoiceActivityDetector.Event) {
        switch event {
        case .speechStarted:
            onSpeechActivity?(true)
        case .speechEnded(let duration):
            onSpeechActivity?(false)
            if duration > 0.4 { noteSpeechOnset() }
            guard isRunning, !pushToTalkActive else { return }
            // Wake-only sessions keep running: the wake phrase is matched on partial results as
            // they arrive, and cutting a session at the end of speech could drop a slow
            // recogniser's "…Kyora". The watchdog recycles long sessions instead.
            if mode == .conversation && duration > 0.25 { finalize() }
        }
    }

    /// Sound that looked like speech ended. Several of them and still no words at all: the
    /// recogniser is deaf on this device, so try the other one.
    private func noteSpeechOnset() {
        speechOnsets += 1
        guard isRunning, !heardAnything, speechOnsets >= 6, Date().timeIntervalSince(listeningSince) > 45 else { return }
        if engine == .classic {
            switchToAnalyzer(reason: "speech was heard as sound but no words came back")
        } else if speechOnsets == 6 {
            onDiagnostic?("SpeechAnalyzer hears sound but returns no words")
        }
    }

    private func armStabilityEndpoint() {
        stabilityTask?.cancel()
        let snapshot = lastPartial
        stabilityTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled, let self else { return }
            guard self.mode == .conversation, !self.finalizing, !self.pushToTalkActive, self.lastPartial == snapshot, !snapshot.isEmpty else { return }
            self.finalize()
        }
    }

    /// End the current utterance: flush the recognisers and wait briefly for final results.
    func finalize() {
        guard mode == .conversation, !finalizing, !sessions.isEmpty else { return }
        finalizing = true
        router.clearRequests()
        for s in sessions.values { s.endAudio() }
        finalizeDeadline?.cancel()
        finalizeDeadline = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            guard let self, self.finalizing else { return }
            self.deliverUtterance()
        }
    }

    private func deliverUtterance() {
        finalizeDeadline?.cancel()
        let choice = bestHypothesis()
        cancelAll()
        finalizing = false
        if let (text, language, confidence) = choice {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                preferredLanguage = language
                if pushToTalkActive { deliveredDuringPushToTalk = true }
                onTestHeard?(trimmed)
                onUtterance?(trimmed, language, confidence)
            }
        }
        if releasingPushToTalk {
            releasingPushToTalk = false
            pushToTalkActive = false
        }
        beginAll()
    }

    /// Choose between the Korean and English hypotheses.
    private func bestHypothesis() -> (String, DetectedLanguage, Double)? {
        var best: (String, DetectedLanguage, Double, Double)?
        for (language, session) in sessions {
            guard let h = session.latest, !h.text.isEmpty else { continue }
            let hangul = Hangul.hangulRatio(h.text)
            var score: Double = h.confidence > 0 ? h.confidence : 0.5
            if language == .korean { score += hangul > 0.5 ? 0.12 : -0.25 }
            if language == .english {
                if hangul > 0 { score -= 0.3 }
                if h.text.split(separator: " ").count >= 2 { score += 0.04 }
            }
            if language == preferredLanguage { score += 0.05 }
            if best == nil || score > best!.3 { best = (h.text, language, h.confidence, score) }
        }
        return best.map { ($0.0, $0.1, $0.2) }
    }

    // MARK: Watchdog

    private func startWatchdog() {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let self else { return }
                self.checkHealth()
            }
        }
    }

    private func checkHealth() {
        guard isRunning else { return }
        let hub = AudioEngineHub.shared
        let signal = router.health()
        // The microphone stopped delivering audio (interruption, route change, the Playground host…).
        if signal.sinceLastBuffer > 3 {
            recoverAudio(reason: "no microphone audio for \(Int(signal.sinceLastBuffer)) s")
            return
        }
        // Echo cancellation delivering only digital silence: fall back to the plain microphone.
        if hub.voiceProcessingEnabled && !heardAnything && signal.buffers > 200 && signal.sinceLastSound > 6 && !hub.isPlaying {
            Log.voice.error("Microphone delivers digital silence with echo cancellation; turning it off")
            onError?("에코 제거를 끄고 마이크를 다시 연결했습니다 · Echo cancellation was muting the microphone; it is now off.")
            hub.setVoiceProcessing(false)
            router.resetHealth()
            restartAll()
            return
        }
        guard !finalizing else { return }
        let wanted = wantedLanguages
        let now = Date()
        // Recycle long sessions (or long wake-mode transcripts) while the user is silent; begin
        // missing ones; drop unwanted ones.
        for (language, s) in sessions where !signal.speaking {
            let old: Bool = now.timeIntervalSince(s.started) > 55
            let wordy: Bool = mode == .wakeOnly && (s.latest?.text.count ?? 0) > 120
            guard old || wordy else { continue }
            end(language)
            scheduleBegin(language, after: 0.1)
        }
        for language in Array(sessions.keys) where !wanted.contains(language) { end(language) }
        for language in wanted where sessions[language] == nil && pendingBegins[language] == nil { begin(language) }
    }

    /// Restart the audio input (rate-limited so a broken route cannot cause a restart storm).
    /// The engine work happens on the audio queue; the main thread only waits for the result.
    private func recoverAudio(reason: String) {
        guard !recoveringAudio else { return }
        let now = Date()
        engineRecoveries = engineRecoveries.filter { now.timeIntervalSince($0) < 60 }
        guard engineRecoveries.count < 5 else { return }
        engineRecoveries.append(now)
        recoveringAudio = true
        Log.voice.error("Restarting audio input: \(reason, privacy: .public)")
        Task { [weak self] in
            do {
                try await AudioEngineHub.shared.restartCapture()
                guard let self else { return }
                self.recoveringAudio = false
                guard self.isRunning else { return }
                self.router.resetHealth()
                self.restartAll()
            } catch {
                self?.recoveringAudio = false
                let message = error.localizedDescription
                Log.voice.error("Audio input restart failed: \(message, privacy: .public)")
            }
        }
    }
}
