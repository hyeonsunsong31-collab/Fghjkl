import KyoraCore
import Foundation
import NaturalLanguage
import SwiftUI
import UIKit
import Observation
import os

enum AssistantPhase: String {
    case asleep, listening, thinking, speaking
}

enum Panel: String, Identifiable {
    case history, brain, settings, browser, help, onboarding, studio, video
    var id: String { rawValue }
}

/// A tap-to-open button under a chat message (an app, call or message iOS refused to open
/// programmatically; a tap by the user is often allowed where code is not).
struct ChatLink: Equatable {
    var url: URL
    var title: String
}

struct ChatMessage: Identifiable, Equatable {
    enum Role: String { case user, assistant, system }
    var id = UUID()
    var role: Role
    var text: String
    var language: DetectedLanguage
    var timestamp = Date()
    var isStreaming = false
    var link: ChatLink?
    /// Names of the files sent with this message.
    var attachmentNames: [String] = []
}

/// The central state of Kyora: owns every service and exposes the UI state.
@MainActor
final class JarvisController {
    static let shared = JarvisController()

    // MARK: UI state
    var phase: AssistantPhase {
        get { access(keyPath: \.phase); return _phase }
        set { withMutation(keyPath: \.phase) { _phase = newValue } }
    }
    private var _phase: AssistantPhase = .asleep
    var isAwake: Bool { phase != .asleep }
    var micMuted: Bool {
        get { access(keyPath: \.micMuted); return _micMuted }
        set { withMutation(keyPath: \.micMuted) { _micMuted = newValue } }
    }
    private var _micMuted: Bool = false
    var voiceMuted: Bool {
        get { access(keyPath: \.voiceMuted); return _voiceMuted }
        set { withMutation(keyPath: \.voiceMuted) { _voiceMuted = newValue } }
    }
    private var _voiceMuted: Bool = false
    var handTrackingEnabled: Bool {
        get { access(keyPath: \.handTrackingEnabled); return _handTrackingEnabled }
        set { withMutation(keyPath: \.handTrackingEnabled) { _handTrackingEnabled = newValue } }
    }
    private var _handTrackingEnabled: Bool = false
    var spaceOpen: Bool {
        get { access(keyPath: \.spaceOpen); return _spaceOpen }
        set { withMutation(keyPath: \.spaceOpen) { _spaceOpen = newValue } }
    }
    private var _spaceOpen: Bool = false
    var activePanel: Panel? {
        get { access(keyPath: \.activePanel); return _activePanel }
        set { withMutation(keyPath: \.activePanel) { _activePanel = newValue } }
    }
    private var _activePanel: Panel?
    var messages: [ChatMessage] {
        get { access(keyPath: \.messages); return _messages }
        set { withMutation(keyPath: \.messages) { _messages = newValue } }
    }
    private var _messages: [ChatMessage] = []
    var partialTranscript: String {
        get { access(keyPath: \.partialTranscript); return _partialTranscript }
        set { withMutation(keyPath: \.partialTranscript) { _partialTranscript = newValue } }
    }
    private var _partialTranscript: String = ""
    var inputLevel: Float {
        get { access(keyPath: \.inputLevel); return _inputLevel }
        set { withMutation(keyPath: \.inputLevel) { _inputLevel = newValue } }
    }
    private var _inputLevel: Float = 0
    var lastTurn: AgentTurnResult? {
        get { access(keyPath: \.lastTurn); return _lastTurn }
        set { withMutation(keyPath: \.lastTurn) { _lastTurn = newValue } }
    }
    private var _lastTurn: AgentTurnResult?
    var currentWorkflow: Workflow? {
        get { access(keyPath: \.currentWorkflow); return _currentWorkflow }
        set { withMutation(keyPath: \.currentWorkflow) { _currentWorkflow = newValue } }
    }
    private var _currentWorkflow: Workflow?
    var deepThinkEnabled: Bool {
        get { access(keyPath: \.deepThinkEnabled); return _deepThinkEnabled }
        set { withMutation(keyPath: \.deepThinkEnabled) { _deepThinkEnabled = newValue } }
    }
    private var _deepThinkEnabled: Bool = false
    var languageMode: LanguageMode {
        get { access(keyPath: \.languageMode); return _languageMode }
        set { withMutation(keyPath: \.languageMode) { _languageMode = newValue } }
    }
    private var _languageMode: LanguageMode = .auto
    var currentLanguage: DetectedLanguage {
        get { access(keyPath: \.currentLanguage); return _currentLanguage }
        set { withMutation(keyPath: \.currentLanguage) { _currentLanguage = newValue } }
    }
    private var _currentLanguage: DetectedLanguage = .english
    var pendingConfirmation: Command? {
        get { access(keyPath: \.pendingConfirmation); return _pendingConfirmation }
        set { withMutation(keyPath: \.pendingConfirmation) { _pendingConfirmation = newValue } }
    }
    private var _pendingConfirmation: Command?
    private var pendingLink: ChatLink?
    var statusNote: String {
        get { access(keyPath: \.statusNote); return _statusNote }
        set { withMutation(keyPath: \.statusNote) { _statusNote = newValue } }
    }
    private var _statusNote: String = ""
    var latticeSample: [NeuronID] {
        get { access(keyPath: \.latticeSample); return _latticeSample }
        set { withMutation(keyPath: \.latticeSample) { _latticeSample = newValue } }
    }
    private var _latticeSample: [NeuronID] = []
    var latticeStats: LatticeTickStats? {
        get { access(keyPath: \.latticeStats); return _latticeStats }
        set { withMutation(keyPath: \.latticeStats) { _latticeStats = newValue } }
    }
    private var _latticeStats: LatticeTickStats?
    var kokoroStatus: String {
        get { access(keyPath: \.kokoroStatus); return _kokoroStatus }
        set { withMutation(keyPath: \.kokoroStatus) { _kokoroStatus = newValue } }
    }
    private var _kokoroStatus: String = "—"
    var kokoroProgress: Double? {
        get { access(keyPath: \.kokoroProgress); return _kokoroProgress }
        set { withMutation(keyPath: \.kokoroProgress) { _kokoroProgress = newValue } }
    }
    private var _kokoroProgress: Double?
    var interruptedWorkflow: Workflow? {
        get { access(keyPath: \.interruptedWorkflow); return _interruptedWorkflow }
        set { withMutation(keyPath: \.interruptedWorkflow) { _interruptedWorkflow = newValue } }
    }
    private var _interruptedWorkflow: Workflow?
    var englishVoice: String {
        get { access(keyPath: \.englishVoice); return _englishVoice }
        set { withMutation(keyPath: \.englishVoice) { _englishVoice = newValue } }
    }
    private var _englishVoice: String = KokoroEngine.defaultVoice

    // MARK: Input status (shown under the chat input)
    /// A request (typed, spoken or tapped) is being carried out.
    var busy: Bool {
        get { access(keyPath: \.busy); return _busy }
        set { withMutation(keyPath: \.busy) { _busy = newValue } }
    }
    private var _busy: Bool = false
    /// The text field has focus (the HUD calms its animations meanwhile).
    var typing: Bool {
        get { access(keyPath: \.typing); return _typing }
        set { withMutation(keyPath: \.typing) { _typing = newValue } }
    }
    private var _typing: Bool = false
    /// There is unsent text in the field: speech not addressed to Kyora is set aside meanwhile
    /// (the microphone hears the keyboard). An empty, focused field doesn't block speech.
    var composing: Bool {
        get { access(keyPath: \.composing); return _composing }
        set { withMutation(keyPath: \.composing) { _composing = newValue } }
    }
    private var _composing: Bool = false
    var voiceState: SpeechInputService.State {
        get { access(keyPath: \.voiceState); return _voiceState }
        set { withMutation(keyPath: \.voiceState) { _voiceState = newValue } }
    }
    private var _voiceState: SpeechInputService.State = .off
    /// The last words the microphone delivered to Kyora.
    var lastHeard: String {
        get { access(keyPath: \.lastHeard); return _lastHeard }
        set { withMutation(keyPath: \.lastHeard) { _lastHeard = newValue } }
    }
    private var _lastHeard: String = ""
    /// Why the last speech was set aside, or a microphone problem.
    var voiceNote: String {
        get { access(keyPath: \.voiceNote); return _voiceNote }
        set { withMutation(keyPath: \.voiceNote) { _voiceNote = newValue } }
    }
    private var _voiceNote: String = ""
    var pushToTalkActive: Bool {
        get { access(keyPath: \.pushToTalkActive); return _pushToTalkActive }
        set { withMutation(keyPath: \.pushToTalkActive) { _pushToTalkActive = newValue } }
    }
    private var _pushToTalkActive: Bool = false
    /// Speech that was heard but set aside (and why), shown briefly under the chat.
    struct IgnoredSpeech: Equatable {
        var text: String
        var reason: String
    }
    var recentlyIgnored: IgnoredSpeech? {
        get { access(keyPath: \.recentlyIgnored); return _recentlyIgnored }
        set { withMutation(keyPath: \.recentlyIgnored) { _recentlyIgnored = newValue } }
    }
    private var _recentlyIgnored: IgnoredSpeech?
    /// Whom Kyora answers (smart / name only / everything) and the optional camera cue.
    var addresseeMode: AddresseeDetector.Mode {
        get { access(keyPath: \.addresseeMode); return _addresseeMode }
        set { withMutation(keyPath: \.addresseeMode) { _addresseeMode = newValue } }
    }
    private var _addresseeMode: AddresseeDetector.Mode = .smart
    var attentionEnabled: Bool {
        get { access(keyPath: \.attentionEnabled); return _attentionEnabled }
        set { withMutation(keyPath: \.attentionEnabled) { _attentionEnabled = newValue } }
    }
    private var _attentionEnabled: Bool = false
    /// The input check sheet (tap the status line under the chat).
    var showInputCheck: Bool {
        get { access(keyPath: \.showInputCheck); return _showInputCheck }
        set { withMutation(keyPath: \.showInputCheck) { _showInputCheck = newValue } }
    }
    private var _showInputCheck: Bool = false
    private var ignoredClear: Task<Void, Never>?
    private var listenSupervisor: Task<Void, Never>?
    private var lastListenAttempt = Date.distantPast
    private var lastTypingActivity = Date.distantPast
    private var lastUtteranceText = ""
    private var lastUtteranceTime = Date.distantPast
    private var queuedVoice: [(text: String, language: DetectedLanguage?, confidence: Double?)] = []
    private var turnStarted = Date.distantPast
    private var turnToken = UUID()
    private var currentTurnModality: InputModality?
    private var lastLevelUpdate = Date.distantPast
    private var shownNotes: [String: Date] = [:]
    private var stallTimer: Timer?
    private var lastTick = CFAbsoluteTimeGetCurrent()
    /// Longest main-thread stall seen (seconds), for diagnostics and the CI input test.
    private(set) var worstStall: Double = 0

    // MARK: Services
    let brain: Brain
    let records = RecordKeeper.shared
    let speechInput = SpeechInputService()
    let speech = SpeechOutputService()
    let scene = SceneController()
    let hands = HandTrackingService()
    /// Live camera vision and screen sharing during the conversation.
    let vision = CameraVisionService()
    let screenShare = ScreenShareService()
    /// Files waiting in the input bar, sent with the next message.
    var attachments: [ChatAttachment] {
        get { access(keyPath: \.attachments); return _attachments }
        set { withMutation(keyPath: \.attachments) { _attachments = newValue } }
    }
    private var _attachments: [ChatAttachment] = []
    /// Files of the current turn (their contents go into the context).
    var turnAttachments: [ChatAttachment] = []
    /// Files of the last turns, for follow-up questions.
    var recentAttachments: [ChatAttachment] = []
    private var readContents: [UUID: AttachmentContent] = [:]
    private var localCopies: [UUID: URL] = [:]
    private var unreadable: Set<UUID> = []
    // Each owns a WKWebView (which starts web processes): made on first use, not at launch.
    lazy var web = WebAgent()
    lazy var music = MusicService()
    let personal = PersonalDataTools()
    let appleFM = AppleFMEngine()
    let deepThink = DeepThinkEngine()
    let fallback = FallbackEngine()
    var timeEstimator = TimeEstimator()
    /// Is heard speech meant for Kyora or for someone else? (Learns the user's voice and corrections.)
    lazy var addressee = AddresseeService()
    /// When Kyora last woke (the wake phrase or a button), and when the latest speech began and ended.
    var wokeAt = Date.distantPast
    private var speechStartedAt: Date?
    private var speechEndedAt: Date?
    lazy var executor = FastCommandExecutor(controller: self)
    lazy var orchestrator = Orchestrator(controller: self)
    lazy var lattice = LatticeSimulator(connectome: brain.connectome)
    var currentRunID: String?
    var currentTask: Task<Void, Never>?
    private var idleTask: Task<Void, Never>?
    private var latticeTask: Task<Void, Never>?
    private let latticeQueue = DispatchQueue(label: "jarvis.lattice", qos: .utility)
    private var possibleBargeIn = false
    private var started = false
    var lastInteraction = Date()

    private init() {
        var mark: Date = Date()
        let brain = Brain()
        // A damaged saved brain must not end every launch: if loading it ever does, the next
        // launch starts with a fresh one (and says so).
        if StartupGuard.run("brain memory") { try? brain.load(from: JarvisPaths.brain) }
        self.brain = brain
        LaunchTimer.step("brain", since: &mark)
        fallback.brain = brain
        restoreSettings()
        LaunchTimer.step("settings", since: &mark)
        ToolRegistry.shared.controller = self
        wireServices()
        wireStudio()
        wireVideo()
        wireVision()
        LaunchTimer.step("wiring", since: &mark)
        if let checkpoint = records.latestUnfinishedCheckpoint() {
            var wf = checkpoint.workflow
            wf.markInterrupted()
            interruptedWorkflow = wf
        }
        LaunchTimer.step("checkpoint", since: &mark)
    }

    // MARK: Startup

    /// Called when the app becomes active for the first time.
    func start() {
        guard !started else { return }
        started = true
        // Launch arguments for automated UI smoke tests (e.g. `-JarvisSkipOnboarding YES -JarvisNoMic YES`).
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: "JarvisSkipOnboarding") { records.setSetting("onboarded", "1") }
        if defaults.bool(forKey: "JarvisNoMic") { micMuted = true }
        if defaults.bool(forKey: "JarvisResetScene") { scene.clear() }
        let onboarded = records.setting("onboarded") == "1" || defaults.bool(forKey: "JarvisSkipOnboarding")
        if !onboarded { activePanel = .onboarding }
        // Tell the user (and whoever helps them) why the previous session ended, if it crashed.
        reportPreviousCrash()
        // The main-thread sampler interrupts the main thread with a signal to read its stack: a
        // diagnostic for the simulator and CI, never on by default on a device.
        #if targetEnvironment(simulator)
        StallSampler.shared.start()
        #else
        if defaults.bool(forKey: "JarvisStallSampler") { StallSampler.shared.start() }
        #endif
        startStallMonitor()
        startListeningSupervisor()
        // The rest starts one step at a time, each noted on disk first: if a step ever ends the
        // app, the next launch skips it and says so (StartupGuard) instead of crashing again.
        let permitted: Bool = SpeechInputService.permissionsGranted
        let startAwake: Bool = onboarded && !defaults.bool(forKey: "JarvisStartAsleep")
        Task { @MainActor [weak self] in
            guard let self else { return }
            // Awake from the start: just talk (or type) to Kyora. "Go to sleep" still works.
            if StartupGuard.run("wake") && startAwake { self.wake(source: .button, speak: false, listen: false) }
            // Listening starts at once whenever it is allowed: no wake phrase, no button to hold.
            if StartupGuard.run("listening") && !self.micMuted && (onboarded || permitted) {
                Task { await self.speechInput.start() }
                try? await Task.sleep(nanoseconds: 200_000_000)
                var waited = 0
                while self.speechInput.isStarting && waited < 40 {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    waited += 1
                }
            }
            self.startupListeningDone = true
            if StartupGuard.run("brain activity") {
                self.startLatticeLoop()
                try? await Task.sleep(nanoseconds: 600_000_000)
            }
            if StartupGuard.run("apple intelligence") {
                self.appleFM.prewarm()
                try? await Task.sleep(nanoseconds: 600_000_000)
            }
            // The large models no longer load during start-up (they made it slow and could get
            // the app ended for memory): the voice model loads once Kyora is up and idle, after a
            // memory check; Deep-Think loads only when it is switched on.
            StartupGuard.step("running")
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            StartupGuard.finished()
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if KokoroEngine.isInstalled && StartupGuard.run("voice model") {
                await self.loadKokoroIfInstalled()
                StartupGuard.finished()
            }
        }
        // CI only (the -D KYORA_CI builds): the iPad's own build leaves the test hooks out, which
        // keeps Swift Playground's compile smaller.
        #if KYORA_CI
        // Automated tests of the real input paths: typing into the actual text field, and speech
        // results fed through the same gate as the microphone's.
        if let text = defaults.string(forKey: "JarvisTypeTest"), !text.isEmpty { runTypeTest(text) }
        if let text = defaults.string(forKey: "JarvisVoiceTest"), !text.isEmpty { runVoiceTest(text) }
        if defaults.bool(forKey: "JarvisAddresseeTest") { runAddresseeTest() }
        if let text = defaults.string(forKey: "JarvisAudioTest"), !text.isEmpty { runAudioTest(text) }
        if let text = defaults.string(forKey: "JarvisStudioTest"), !text.isEmpty { runStudioTest(text) }
        if defaults.bool(forKey: "JarvisVisionTest") { runVisionTest() }
        if defaults.bool(forKey: "JarvisVideoTest") { runVideoTest() }
        if defaults.bool(forKey: "JarvisLogTargets") { logTouchTargets() }
        if defaults.bool(forKey: "JarvisKeyboardTest") { runKeyboardTest() }
        if defaults.bool(forKey: "JarvisAttachmentTest") { runAttachmentTest() }
        // Scripted conversation for automated end-to-end tests, e.g.
        // `-JarvisScript "open the 3D space || make three red cubes || clone it twice"`.
        if let script = defaults.string(forKey: "JarvisScript"), !script.isEmpty { runScript(script) }
        // Automated test of the onboarding "Begin" button (wake with speech and microphone).
        if defaults.bool(forKey: "JarvisPressBegin") {
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                self?.completeOnboarding()
            }
        }
        // Automated test of the emergency wake button (pressed twice: asleep, then awake).
        if defaults.bool(forKey: "JarvisPressEmergency") {
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                self?.emergencyWake()
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                self?.emergencyWake()
            }
        }
        #endif
    }

    /// The previous session's crash, and what the start-up guard switched off because of it, in
    /// the conversation (with where the full reports are).
    private func reportPreviousCrash() {
        var lines: [String] = []
        if let report = CrashLog.previousReport {
            let reason: String = report.split(separator: "\n").prefix(3).joined(separator: " · ")
            lines.append("\u{26A0}\u{FE0E} 지난 실행이 비정상 종료되었습니다 · The previous session crashed: " + reason)
        } else if let step = StartupGuard.previousFailure, step != "launch", step != "running" {
            lines.append("\u{26A0}\u{FE0E} 지난 실행이 시작 단계 '\(step)'에서 끝났습니다 · The previous launch ended while starting '\(step)'.")
        }
        if StartupGuard.safeMode {
            lines.append("안전 모드로 시작했습니다: 지난 실행이 시작을 끝내지 못해 뇌 활동·음성 모델·Apple Intelligence 예열을 이번에는 건너뛰었습니다. 다음 실행은 평소대로 시작합니다. · Started in safe mode: the previous launch did not finish starting, so brain activity, the voice model and the Apple Intelligence warm-up wait this time. The next launch starts normally.")
        }
        if !StartupGuard.disabled.isEmpty {
            let off: String = StartupGuard.disabled.sorted().joined(separator: ", ")
            lines.append("안전하게 시작하려고 끈 기능: \(off) — 입력 점검 화면(대화창 아래 상태 줄)에서 다시 켤 수 있습니다 · Switched off to start safely: \(off) — switch it back on in the input check (the status line under the chat).")
        }
        guard !lines.isEmpty else { return }
        lines.append("(파일 앱 › Kyora › Logs › previous-crash.txt · startup.txt)")
        let text: String = lines.joined(separator: "\n")
        appendMessage(.assistant, text, language: currentLanguage)
        InputDiagnostics.shared.note("Previous session: " + (StartupGuard.previousFailure ?? "crashed"))
    }

    /// The input check's "switch back on" for a start-up step the guard had switched off.
    func enableStartupStep(_ name: String) {
        StartupGuard.enable(name)
        InputDiagnostics.shared.note("Start-up step switched back on: " + name)
        switch name {
        case "wake": wake(source: .button, speak: false)
        case "listening": listenNow()
        case "brain activity": startLatticeLoop()
        case "apple intelligence": appleFM.prewarm()
        case "voice model": Task { await loadKokoroIfInstalled() }
        case "deep think": if deepThinkEnabled { setDeepThink(true) }
        case "picture in picture": PresenceManager.shared.configurePiP()
        default: break
        }
    }

    /// The app came to the foreground: make sure Kyora is listening again.
    func appBecameActive() {
        start()
        // During start-up the guarded "listening" step starts the microphone (once, noted on disk).
        guard startupListeningDone, listeningAllowed else { return }
        guard !micMuted, records.setting("onboarded") == "1" || SpeechInputService.permissionsGranted else { return }
        speechInput.ensureListening()
    }

    /// The guarded start-up has passed its "listening" step (run or skipped).
    private var startupListeningDone = false
    /// The user asked to listen (TALK, MIC) even though start-up skipped listening after a crash.
    private var userAskedToListen = false
    /// Automatic listening is on: not switched off by the start-up guard, or asked for by the user.
    private var listeningAllowed: Bool { userAskedToListen || !StartupGuard.isDisabled("listening") }

    /// Keeps the microphone listening: if it is off while it should be on (a failed start, iOS
    /// taking the audio away, a permission granted later), it is started again.
    private func startListeningSupervisor() {
        listenSupervisor?.cancel()
        listenSupervisor = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard let self else { return }
                self.superviseListening()
            }
        }
    }

    private func superviseListening() {
        guard startupListeningDone, listeningAllowed else { return }
        guard !micMuted, !pushToTalkActive else { return }
        guard records.setting("onboarded") == "1" || SpeechInputService.permissionsGranted else { return }
        guard !speechInput.isRunning, !speechInput.isStarting else { return }
        if case .denied = voiceState { return }
        var wait: Double = 3
        if case .failed = voiceState { wait = 20 }
        guard Date().timeIntervalSince(lastListenAttempt) >= wait else { return }
        lastListenAttempt = Date()
        Log.voice.info("Listening supervisor: the microphone was off; starting it")
        Task { await speechInput.start() }
    }

    /// TALK tapped: listen now, hands-free — wake up, microphone on, a fresh recognition session.
    /// Then the user just speaks; the end of the sentence is found automatically.
    func listenNow() {
        userAskedToListen = true
        lastInteraction = Date()
        speech.stop()
        voiceNote = ""
        recentlyIgnored = nil
        if records.setting("onboarded") != "1" {
            records.setSetting("onboarded", "1")
            if activePanel == .onboarding { showPanel(nil) }
        }
        if micMuted {
            micMuted = false
            records.setSetting("micMuted", "0")
            PresenceManager.shared.refresh()
        }
        if !isAwake { wake(source: .button, speak: false) }
        speechInput.mode = .conversation
        speechInput.ensureListening(restart: true)
        Log.voice.info("TALK tapped: listening hands-free")
    }

    /// Submits each `||`-separated command in turn, waiting for the previous turn
    /// (and its spoken reply) to finish, exactly as if it had been typed.
    private func runScript(_ script: String) {
        let commands = script.components(separatedBy: "||")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            for command in commands {
                guard let self else { return }
                Log.agent.info("Script command: \(command, privacy: .public)")
                self.submit(command, modality: .text)
                var ticks = 0
                // Up to 30 s per command (finding and loading a song takes a while).
                while (self.currentTask != nil || self.speech.isSpeaking) && ticks < 120 {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    ticks += 1
                }
                try? await Task.sleep(nanoseconds: 800_000_000)
            }
        }
    }

    /// Studio results reach the conversation like any other reply: what was made, the link for
    /// web products, the problems found if any.
    private func wireStudio() {
        StudioController.shared.onFinished = { [weak self] request, outcome, link in
            guard let self else { return }
            let language: DetectedLanguage = request.korean ? .korean : .english
            var text = outcome.summary
            let problems = outcome.checks.filter { $0.hasPrefix("✗") }
            if !problems.isEmpty { text += "\n" + problems.prefix(3).joined(separator: "\n") }
            self.appendMessage(.assistant, text, language: language)
            self.records.logMessage(role: "assistant", text: text, language: language, runID: nil)
            if let link { self.offerLink(link, title: request.korean ? "결과물 열기" : "Open the result") }
            if outcome.ok {
                let spoken = request.korean ? "완성했습니다. 스튜디오에서 바로 확인하실 수 있습니다." : "It's ready, sir. You can try it in the studio now."
                self.speech.speak(spoken, language: language)
            }
        }
    }

    /// A finished video reaches the conversation like any other reply, and the studio
    /// panel opens on it so it can be played straight away.
    private func wireVideo() {
        VideoStudio.shared.onFinished = { [weak self] result, sentence in
            guard let self else { return }
            let language: DetectedLanguage = VideoStudio.shared.korean ? .korean : .english
            self.appendMessage(.assistant, sentence, language: language)
            self.records.logMessage(role: "assistant", text: sentence, language: language, runID: nil)
            if result != nil {
                self.showPanel(.video)
                let spoken: String = language == .korean ? "영상이 완성되었습니다. 영상 스튜디오에서 바로 보실 수 있습니다." : "The video is ready, sir. It's playing in the video studio."
                self.speech.speak(spoken, language: language)
            } else {
                self.speech.speak(sentence, language: language)
            }
        }
    }

    // MARK: Files sent to Kyora

    /// Files picked, dropped or pasted: copied into Kyora's inbox and read in the background,
    /// then sent with the next message.
    func attach(urls: [URL]) {
        for url in urls {
            let item = ChatAttachment(url: url, name: url.lastPathComponent, size: 0)
            attachments.append(item)
            let id = item.id
            // Copying a big video, or downloading a file from iCloud first, takes time: never on the main thread.
            Task.detached(priority: .userInitiated) {
                guard let local = JarvisController.copyToInbox(url) else {
                    await MainActor.run { JarvisController.shared.attachmentFailed(id) }
                    return
                }
                let size: Int = ((try? FileManager.default.attributesOfItem(atPath: local.path)[.size]) as? Int) ?? 0
                await MainActor.run { JarvisController.shared.attachmentCopied(id, to: local, size: size) }
                let content = await AttachmentReader.read(local)
                await MainActor.run { JarvisController.shared.attachmentRead(id, content) }
            }
        }
    }

    func attach(image: UIImage, name: String) {
        guard let data = image.jpegData(compressionQuality: 0.9) else { return }
        let url = Inbox.newFolder().appendingPathComponent(name.hasSuffix(".jpg") ? name : name + ".jpg")
        guard (try? data.write(to: url)) != nil else { return }
        attach(urls: [url])
    }

    /// The camera's current view as a picture in the input bar.
    func attachCameraPhoto() async {
        if let url = await vision.capturePhoto() { attach(urls: [url]) }
    }

    func removeAttachment(_ id: UUID) {
        attachments.removeAll { $0.id == id }
    }

    private func attachmentCopied(_ id: UUID, to local: URL, size: Int) {
        localCopies[id] = local
        if let i = attachments.firstIndex(where: { $0.id == id }) {
            attachments[i].url = local
            attachments[i].size = size
        }
    }

    private func attachmentFailed(_ id: UUID) {
        unreadable.insert(id)
        if let i = attachments.firstIndex(where: { $0.id == id }) {
            attachments[i].state = .failed(currentLanguage == .korean ? "파일을 열 수 없습니다" : "could not open the file")
        }
        Log.agent.error("Attachment: could not copy a file")
    }

    private func attachmentRead(_ id: UUID, _ content: AttachmentContent) {
        readContents[id] = content
        if let i = attachments.firstIndex(where: { $0.id == id }) {
            attachments[i].content = content
            attachments[i].state = .ready
        }
        Log.agent.info("Attachment read: \(content.summary, privacy: .public)")
    }

    /// The files of a message with their contents (waits up to `timeout` for files still being read).
    func waitForAttachments(_ files: [ChatAttachment], timeout: Double = 40) async -> [ChatAttachment] {
        let started = Date()
        while Date().timeIntervalSince(started) < timeout {
            if files.allSatisfy({ (f: ChatAttachment) -> Bool in isSettled(f) }) { break }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        // A loop, not a multi-statement closure (Swift Playground's type-checker memory limit).
        var out: [ChatAttachment] = []
        for f in files {
            var copy = f
            if let local = localCopies[f.id] { copy.url = local }
            if copy.content == nil, let c = readContents[f.id] { copy.content = c }
            copy.state = copy.content == nil ? .failed("not read") : .ready
            out.append(copy)
        }
        return out
    }

    /// The file has been read (or found unreadable).
    private func isSettled(_ f: ChatAttachment) -> Bool {
        if f.content != nil { return true }
        if readContents[f.id] != nil { return true }
        return unreadable.contains(f.id)
    }

    /// Keep the files of the last turns for follow-up questions.
    func rememberAttachments(_ files: [ChatAttachment]) {
        guard !files.isEmpty else { return }
        recentAttachments = Array((files + recentAttachments).prefix(5))
        turnAttachments = []
    }

    /// Copy a picked file into Kyora's inbox. A coordinated read first downloads a file that is
    /// only in iCloud. Runs off the main thread.
    nonisolated private static func copyToInbox(_ url: URL) -> URL? {
        if url.path.hasPrefix(Inbox.root.path) { return url }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let target = Inbox.newFolder().appendingPathComponent(url.lastPathComponent)
        var copied = false
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [.withoutChanges], error: &coordinationError) { readable in
            copied = (try? FileManager.default.copyItem(at: readable, to: target)) != nil
        }
        if !copied {
            copied = (try? FileManager.default.copyItem(at: url, to: target)) != nil
        }
        return copied ? target : nil
    }

    /// New screenshots shared during the conversation are described as they arrive.
    private func wireVision() {
        screenShare.onScreenshot = { [weak self] summary in
            guard let self else { return }
            let ko: Bool = self.currentLanguage == .korean
            let text: String = (ko ? "화면을 봤습니다. " : "I can see your screen, sir. ") + summary.sentence(korean: ko)
            self.appendMessage(.assistant, text, language: self.currentLanguage)
            self.records.logMessage(role: "assistant", text: text, language: self.currentLanguage, runID: nil)
            self.speech.speak(text, language: self.currentLanguage)
        }
    }

    private func restoreSettings() {
        // Once, with this version: input settings left by earlier versions (a muted microphone,
        // echo cancellation on, falling asleep after a few minutes) go back to the defaults that
        // keep typing and hands-free listening working.
        if records.setting("inputDefaultsVersion") != "2" {
            records.setSetting("micMuted", "0")
            records.setSetting("idleMinutes", "0")
            UserDefaults.standard.removeObject(forKey: AudioEngineHub.voiceProcessingKey)
            records.setSetting("inputDefaultsVersion", "2")
            Log.voice.info("Input settings reset to the hands-free defaults (once)")
        }
        micMuted = records.setting("micMuted") == "1"
        voiceMuted = records.setting("voiceMuted") == "1"
        if let v = records.setting("voice") {
            // The voice became a British woman's; an older saved man's voice moves to the default.
            englishVoice = KokoroEngine.britishVoices.contains(v) ? v : KokoroEngine.defaultVoice
        }
        if let m = records.setting("languageMode").flatMap(LanguageMode.init(rawValue:)) { languageMode = m }
        if let r = records.setting("speechRate").flatMap(Float.init) { speech.rate = r }
        if let t = records.setting("timeEstimator").flatMap({ $0.data(using: .utf8) }),
           let te = try? JSONDecoder().decode(TimeEstimator.self, from: t) { timeEstimator = te }
        speech.muted = voiceMuted
        speech.englishVoice = englishVoice
        speechInput.languageMode = languageMode
        addresseeMode = addressee.mode
        attentionEnabled = addressee.attentionEnabled
    }

    private func wireServices() {
        CommandGrammar.isKnownApp = { (name: String) -> Bool in AppCatalog.find(name) != nil }
        speechInput.onWake = { [weak self] match in
            guard let self else { return }
            // The wake phrase and "Kyora, …" are the user's own voice talking to Kyora.
            self.addressee.enrollCurrentVoice("wake phrase")
            self.wokeAt = Date()
            self.wake(source: .voice)
            if !match.trailingCommand.isEmpty {
                self.submit(match.trailingCommand, modality: .voice, language: match.language)
            }
        }
        speechInput.onPartial = { [weak self] text in
            guard let self else { return }
            self.partialTranscript = text
            self.noteWordsHeard()
            self.checkBargeIn(partial: text)
        }
        speechInput.onUtterance = { [weak self] text, language, confidence in
            guard let self else { return }
            self.partialTranscript = ""
            self.noteWordsHeard()
            let conf = String(format: "%.2f", confidence)
            InputDiagnostics.shared.note("Speech recognised: \(text.count) characters, \(language.rawValue), confidence \(conf)")
            self.handleHeard(text, language: language, confidence: confidence)
        }
        speechInput.onState = { [weak self] state in
            guard let self else { return }
            self.voiceState = state
            let name: String = String(describing: state)
            Log.voice.info("Voice state: \(name, privacy: .public)")
            InputDiagnostics.shared.note("Voice: " + name)
        }
        speechInput.onNothingHeard = { [weak self] in
            guard let self else { return }
            let ko = self.currentLanguage == .korean
            self.appendMessage(.assistant, ko ? "잘 듣지 못했습니다. 다시 한 번 말씀해 주십시오." : "I didn't catch that, sir. Please say it again.", language: self.currentLanguage)
        }
        speechInput.onSpeechActivity = { [weak self] speaking in
            guard let self else { return }
            if speaking {
                self.speechStartedAt = Date()
            } else {
                self.speechEndedAt = Date()
            }
            if speaking && self.speech.isSpeaking { self.possibleBargeIn = true }
        }
        speechInput.onVoice = { [weak self] features in
            guard let self else { return }
            let jarvisTalking: Bool = self.speech.isSpeaking || self.speech.secondsSinceSpeechEnded < 0.6
            self.addressee.noteVoice(features, jarvisSpeaking: jarvisTalking)
        }
        speechInput.onLevel = { [weak self] level in self?.updateLevel(level) }
        speechInput.onError = { [weak self] message in
            InputDiagnostics.shared.lastError = message
            InputDiagnostics.shared.note("Voice problem: " + message)
            self?.reportVoiceProblem(message)
        }
        speechInput.onDiagnostic = { line in InputDiagnostics.shared.note(line) }

        speech.onSpeakingChanged = { [weak self] speaking in
            guard let self else { return }
            let state: String = speaking ? "started" : "ended"
            Log.voice.info("Speaking \(state, privacy: .public)")
            if speaking {
                self.phase = .speaking
                self.brain.setSpeaking(true)
            } else if self.phase == .speaking {
                self.phase = .listening
                self.brain.setSpeaking(false)
                self.possibleBargeIn = false
            }
            if !speaking { self.freshSessionAfterSpeech() }
        }

        hands.onEvents = { [weak self] events in self?.handleHandEvents(events) }
    }

    /// Words came from the recogniser (for the input check; at most one entry every 3 s).
    private func noteWordsHeard() {
        let diagnostics = InputDiagnostics.shared
        let now = Date()
        let previous: Date = diagnostics.lastWords ?? .distantPast
        diagnostics.lastWords = now
        if now.timeIntervalSince(previous) > 3 { diagnostics.note("Hearing words") }
    }

    /// Without echo cancellation the microphone heard Kyora's own sentence: once it has finished
    /// (and its sound has died away), recognition starts afresh, so what the user says next is
    /// not mixed with Kyora's words.
    private func freshSessionAfterSpeech() {
        guard !AudioEngineHub.shared.voiceProcessingEnabled else { return }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard let self, !self.speech.isSpeaking, self.speechInput.isRunning, !self.speechInput.pushToTalkActive else { return }
            self.speechInput.restartAll()
        }
    }

    /// Addressed by name, or a command the grammar recognises clearly ("pause", "다음 곡").
    static func isMeantForJarvis(_ text: String) -> Bool {
        let lower: String = text.lowercased()
        let names: [String] = ["kyora", "쿄라", "교라", "꾜라"]
        if names.contains(where: { lower.contains($0) }) { return true }
        let parsed = CommandGrammar().parse(text)
        return !parsed.isEmpty && parsed.confidence >= 0.8
    }

    // MARK: Wake / sleep

    /// `listen: false` leaves starting the microphone to the caller (the guarded start-up).
    func wake(source: InputModality, speak: Bool = true, listen: Bool = true) {
        CrashLog.breadcrumb("wake")
        lastInteraction = Date()
        let wasAsleep = !isAwake
        if wasAsleep { wokeAt = Date() }
        phase = .listening
        brain.wake()
        speechInput.mode = .conversation
        if listen && !micMuted { speechInput.ensureListening() }
        if wasAsleep && speak {
            appendMessage(.assistant, Persona.wakeResponse, language: .english)
            records.logMessage(role: "assistant", text: Persona.wakeResponse, language: .english, runID: nil)
            speech.speak(Persona.wakeResponse, language: .english)
        }
        CrashLog.breadcrumb("wake: Apple Intelligence prewarm")
        appleFM.prewarm()
        scheduleIdleSleep()
        CrashLog.breadcrumb("wake: hologram presence")
        PresenceManager.shared.awakeStateChanged(true)
        addressee.updateAttention(awake: true)
        CrashLog.breadcrumb("awake")
    }

    /// The onboarding "Begin" button: remember onboarding, close the card, wake up and answer
    /// ("Kyora at your service, sir." — also when Kyora was already awake).
    func completeOnboarding() {
        CrashLog.breadcrumb("onboarding: begin")
        records.setSetting("onboarded", "1")
        showPanel(nil)
        respondToWake(source: .button)
    }

    /// Speak "Kyora at your service, sir." — always, even when already awake
    /// (typed or repeated wake phrase, emergency button).
    func respondToWake(source: InputModality = .text) {
        if !isAwake {
            wake(source: source, speak: false)
        } else {
            lastInteraction = Date()
            scheduleIdleSleep()
        }
        wokeAt = Date()
        speech.stop()
        appendMessage(.assistant, Persona.wakeResponse, language: .english)
        records.logMessage(role: "assistant", text: Persona.wakeResponse, language: .english, runID: nil)
        speech.speak(Persona.wakeResponse, language: .english)
        let from: String = source.rawValue
        Log.agent.info("Wake response (\(from, privacy: .public))")
    }

    /// The emergency wake button: always answers and makes sure Kyora is listening
    /// again — the dependable way back when the voice wake did not catch.
    func emergencyWake() {
        CrashLog.breadcrumb("emergency wake")
        Log.agent.info("Emergency wake pressed")
        if activePanel == .onboarding {
            records.setSetting("onboarded", "1")
            showPanel(nil)
        }
        cancelCurrentTurn()
        // Fresh recognition sessions (and a restarted microphone if it had stopped).
        if !micMuted { speechInput.ensureListening(restart: true) }
        respondToWake(source: .button)
    }

    /// Answer Kyora's "Shall I …?" question with the on-screen Yes / No buttons.
    func answerConfirmation(_ yes: Bool) {
        let ko: Bool = currentLanguage == .korean
        let answer: String = yes ? (ko ? "네" : "Yes") : (ko ? "아니요" : "No")
        submit(answer, modality: .button, language: currentLanguage)
    }

    func sleep() {
        phase = .asleep
        brain.sleep()
        speechInput.mode = .wakeOnly
        partialTranscript = ""
        idleTask?.cancel()
        // Asleep, Kyora neither looks nor watches the screen (privacy, battery).
        vision.stop()
        screenShare.stop()
        addressee.updateAttention(awake: false)
        saveBrain()
        PresenceManager.shared.awakeStateChanged(false)
    }

    /// Return to wake-word listening after a long silence (Kyora stays active in the background).
    private func scheduleIdleSleep() {
        idleTask?.cancel()
        idleTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                guard let self, self.isAwake else { return }
                // 0 (the default) = stay awake: Kyora keeps listening until told to sleep.
                let minutes: Double = self.records.setting("idleMinutes").flatMap(Double.init) ?? 0
                guard minutes > 0 else { continue }
                let limit = minutes * 60
                if Date().timeIntervalSince(self.lastInteraction) > limit && !self.speech.isSpeaking && self.currentTask == nil {
                    self.sleep()
                    return
                }
            }
        }
    }

    // MARK: Input

    /// Typed and spoken messages take the files in the input bar with them.
    private static func carriesFiles(_ modality: InputModality) -> Bool {
        switch modality {
        case .text, .voice: return true
        default: return false
        }
    }

    func submit(_ text: String, modality: InputModality, language: DetectedLanguage? = nil, confidence: Double? = nil) {
        var clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Files in the input bar travel with the next typed or spoken message.
        var files: [ChatAttachment] = []
        if Self.carriesFiles(modality) { files = attachments }
        guard !clean.isEmpty || !files.isEmpty else { return }
        if clean.isEmpty { clean = AttachmentRouting.defaultRequest(korean: currentLanguage == .korean, count: files.count) }
        if !files.isEmpty { attachments = [] }
        if modality == .text && files.isEmpty, let correction = AddresseeDetector.correction(clean),
           applyAddresseeCorrection(correction, said: clean, typed: true) { return }
        InputDiagnostics.shared.note("Request received (\(modality.rawValue), \(clean.count) characters)")
        lastInteraction = Date()
        pendingLink = nil
        if !isAwake && modality != .voice { wake(source: modality, speak: false) }
        // Speech never cancels a typed or tapped request that is still being carried out (the
        // microphone hears keyboard clicks and Kyora itself); it waits its turn. "Stop" interrupts,
        // and so does any speech once the request has run for 20 s (it must never trap the voice).
        let turnAge: Double = Date().timeIntervalSince(turnStarted)
        if modality == .voice, files.isEmpty, currentTask != nil, let running = currentTurnModality, running != .voice,
           !VoiceGate.isStopCommand(clean), turnAge < 20 {
            queuedVoice.append((clean, language, confidence))
            Log.voice.info("Voice input queued behind a typed request")
            return
        }
        cancelCurrentTurn()
        // Show the request at once: input visibly works even while it is being carried out.
        let shown: DetectedLanguage
        switch languageMode {
        case .korean: shown = .korean
        case .english: shown = .english
        case .auto: shown = language ?? detectLanguage(clean)
        }
        appendMessage(.user, clean, language: shown, attachments: files.map(\.name))
        let token = UUID()
        turnToken = token
        turnStarted = Date()
        currentTurnModality = modality
        busy = true
        let started = Date()
        currentTask = Task { [weak self] in
            await self?.orchestrator.handle(clean, modality: modality, languageHint: language, confidence: confidence, alreadyShown: true,
                                            attachments: files)
            guard let self, self.turnToken == token else { return }
            self.currentTask = nil
            self.currentTurnModality = nil
            self.busy = false
            let secs = String(format: "%.2f", Date().timeIntervalSince(started))
            let source: String = modality.rawValue
            Log.agent.info("Input handled (\(source, privacy: .public)) in \(secs, privacy: .public)s")
            InputDiagnostics.shared.note("Request done (\(source)) in \(secs) s")
            if !self.queuedVoice.isEmpty {
                let next = self.queuedVoice.removeFirst()
                self.submit(next.text, modality: .voice, language: next.language, confidence: next.confidence)
            }
        }
    }

    /// Speech from the microphone: through the voice gate, then like any other input.
    private func handleHeard(_ text: String, language: DetectedLanguage, confidence: Double) {
        let context = voiceContext()
        // "I was talking to you" / "I wasn't talking to you": put right what the last decision got wrong.
        if let correction = AddresseeDetector.correction(text), applyAddresseeCorrection(correction, said: text, typed: false) { return }
        if case .drop(let reason) = VoiceGate.utterance(text, confidence: confidence, context: context) {
            Log.voice.info("Voice gate: dropped (\(reason, privacy: .public))")
            InputDiagnostics.shared.note("Speech set aside: " + reason)
            voiceNote = reason
            noteIgnored(text, reason: reason)
            return
        }
        // While a song plays the microphone hears it too: only take speech meant for Kyora.
        let answersQuestion: Bool = pendingConfirmation != nil && ConfirmationReply.classify(text) != nil
        if music.isPlaying && !answersQuestion && !context.pushToTalk && !JarvisController.isMeantForJarvis(text) {
            Log.voice.info("Voice gate: dropped (music)")
            InputDiagnostics.shared.note("Speech set aside: music playing")
            voiceNote = "music"
            noteIgnored(text, reason: "music")
            return
        }
        // Talking to Kyora, or to someone else in the room?
        if context.pushToTalk {
            addressee.noteDirected(text, language: language)
            addressee.enrollCurrentVoice("push-to-talk")
        } else {
            let verdict = addressee.judge(text, context: addresseeContext(), speechFrom: speechStartedAt, to: speechEndedAt)
            addressee.noteDecision(verdict, text: text, language: language)
            let p: String = String(format: "%.2f", verdict.probability)
            let cues: String = verdict.cues.joined(separator: ",")
            if !verdict.directed {
                Log.voice.info("Addressee: someone else (p=\(p, privacy: .public); \(cues, privacy: .public))")
                InputDiagnostics.shared.note("Speech set aside: for someone else (p=" + p + "; " + cues + ")")
                voiceNote = "someone else"
                noteIgnored(text, reason: "someone else")
                return
            }
            Log.voice.info("Addressee: for me (p=\(p, privacy: .public); \(cues, privacy: .public))")
        }
        recentlyIgnored = nil
        lastUtteranceText = text
        lastUtteranceTime = Date()
        lastHeard = text
        voiceNote = ""
        Log.voice.info("Voice gate: accepted")
        submit(text, modality: .voice, language: language, confidence: confidence)
    }

    /// What is going on around a heard sentence, for deciding whom it was meant for.
    private func addresseeContext() -> AddresseeDetector.Context {
        var c = AddresseeDetector.Context()
        c.jarvisSpeaking = speech.isSpeaking
        c.secondsSinceJarvisSpoke = speech.secondsSinceSpeechEnded
        let reply: String = messages.last(where: { $0.role == .assistant })?.text ?? ""
        c.lastJarvisReply = reply
        let end: String = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        c.jarvisAskedQuestion = end.hasSuffix("?") || end.hasSuffix("까요") || end.hasSuffix("까?")
        c.pendingConfirmation = pendingConfirmation != nil
        if let last = addressee.lastAccepted {
            c.lastDirected = last.text
            c.secondsSinceLastDirected = Date().timeIntervalSince(last.at)
        }
        c.secondsSinceWake = Date().timeIntervalSince(wokeAt)
        c.mediaPlaying = music.isPlaying
        return c
    }

    /// "I was talking to you" replays the sentence set aside; "I wasn't talking to you" stops and
    /// learns. False when there is nothing to put right (then it is an ordinary sentence).
    @discardableResult
    func applyAddresseeCorrection(_ correction: AddresseeDetector.Correction, said text: String, typed: Bool) -> Bool {
        let ko: Bool = Hangul.hangulRatio(text) > 0.2 || currentLanguage == .korean
        switch correction {
        case .wasForJarvis:
            guard let ignored = addressee.claimLastIgnored() else { return false }
            Log.voice.info("Addressee: correction — the sentence set aside was for me; carrying it out")
            recentlyIgnored = nil
            voiceNote = ""
            submit(ignored.text, modality: typed ? .text : .voice, language: ignored.language)
            return true
        case .notForJarvis:
            guard addressee.disownLastAccepted() else { return false }
            Log.voice.info("Addressee: correction — that sentence was not for me")
            cancelCurrentTurn()
            if typed { appendMessage(.user, text, language: ko ? .korean : .english) }
            let reply: String = ko ? "실례했습니다. 끼어들지 않겠습니다." : "My apologies, sir. I shall stay out of it."
            appendMessage(.assistant, reply, language: ko ? .korean : .english)
            records.logMessage(role: "assistant", text: reply, language: ko ? .korean : .english, runID: nil)
            speech.speak(reply, language: ko ? .korean : .english)
            return true
        }
    }

    /// The "for me" button next to speech set aside as someone else's.
    func claimIgnoredSpeech() {
        _ = applyAddresseeCorrection(.wasForJarvis, said: "", typed: false)
    }

    func setAddresseeMode(_ mode: AddresseeDetector.Mode) {
        addressee.mode = mode
        addresseeMode = mode
    }

    func setAttention(_ on: Bool) {
        addressee.attentionEnabled = on
        attentionEnabled = on
        addressee.updateAttention(awake: isAwake)
    }

    func resetAddresseeLearning() {
        addressee.resetLearning()
    }

    private func noteIgnored(_ text: String, reason: String) {
        // Kyora's own voice is expected and not worth showing.
        guard reason != "echo" && reason != "filler" && reason != "empty" else { return }
        recentlyIgnored = IgnoredSpeech(text: text, reason: reason)
        ignoredClear?.cancel()
        ignoredClear = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard !Task.isCancelled else { return }
            self?.recentlyIgnored = nil
        }
    }

    private func voiceContext() -> VoiceGate.Context {
        var c = VoiceGate.Context()
        c.jarvisSpeaking = speech.isSpeaking
        c.secondsSinceSpeechEnded = speech.secondsSinceSpeechEnded
        c.spokenRecently = speech.recentSpokenText(within: 8)
        c.typing = composing || Date().timeIntervalSince(lastTypingActivity) < 2.5
        c.pushToTalk = speechInput.pushToTalkActive
        c.secondsSinceLastUtterance = Date().timeIntervalSince(lastUtteranceTime)
        c.lastUtterance = lastUtteranceText
        c.userInterrupted = Date().timeIntervalSince(lastSpeechInterruption) < 4
        return c
    }

    /// The text field gained or lost focus.
    func setTyping(_ on: Bool) {
        if typing != on { typing = on }
    }

    /// The text in the field changed.
    func noteTyping(hasText: Bool) {
        lastTypingActivity = Date()
        if composing != hasText { composing = hasText }
    }

    /// Hold-to-talk: listen while the button is held, then carry out what was said.
    func pushToTalk(_ down: Bool) {
        if down { userAskedToListen = true }
        if down {
            guard !pushToTalkActive else { return }
            pushToTalkActive = true
            speech.stop()
            voiceNote = ""
            if micMuted { setMicMuted(false) }
            if !isAwake { wake(source: .button, speak: false) }
            speechInput.mode = .conversation
            speechInput.beginPushToTalk()
        } else {
            guard pushToTalkActive else { return }
            pushToTalkActive = false
            speechInput.endPushToTalk()
        }
    }

    /// Mic level for the HUD, at most ~10 updates a second (each one redraws views).
    private func updateLevel(_ level: Float) {
        let now = Date()
        let change: Float = abs(level - inputLevel)
        guard change > 0.02, now.timeIntervalSince(lastLevelUpdate) > 0.1 || change > 0.3 else { return }
        lastLevelUpdate = now
        inputLevel = level
    }

    /// A microphone or recognition problem: say so in the conversation (not only in a log), with a
    /// way to fix it.
    private func reportVoiceProblem(_ message: String) {
        statusNote = message
        voiceNote = message
        let now = Date()
        if let last = shownNotes[message], now.timeIntervalSince(last) < 120 { return }
        shownNotes[message] = now
        Log.voice.error("Voice problem shown to the user")
        if voiceState == .denied, let url = URL(string: UIApplication.openSettingsURLString) {
            offerLink(url, title: currentLanguage == .korean ? "설정 열기" : "Open Settings")
        }
        appendMessage(.assistant, "⚠︎ " + message, language: currentLanguage)
    }

    func choose(_ option: SuggestedOption) {
        records.markOptionChosen(option.id)
        submit(option.utterance, modality: .button)
    }

    /// When the user last cut Kyora off mid-sentence.
    var lastSpeechInterruption = Date.distantPast

    /// Stop speaking and cancel any running generation (barge-in / new command).
    func cancelCurrentTurn() {
        if speech.isSpeaking {
            orchestrator.noteInterruption()
            lastSpeechInterruption = Date()
        }
        speech.stop()
        currentTask?.cancel()
        currentTask = nil
        currentTurnModality = nil
        turnToken = UUID()
        busy = false
    }

    private func checkBargeIn(partial: String) {
        guard speech.isSpeaking else { return }
        // Only a real interruption ("stop", "Kyora", a clearly different sentence) cuts Kyora
        // off; its own voice coming back through the microphone does not.
        guard speechInput.pushToTalkActive || (possibleBargeIn && VoiceGate.bargeIn(partial: partial, context: voiceContext())) else { return }
        // Talking to someone else while Kyora speaks ("민수야, 잠깐만…") is not an interruption.
        if !speechInput.pushToTalkActive && !VoiceGate.containsBargeInWord(partial) {
            let verdict = addressee.judge(partial, context: addresseeContext(), speechFrom: speechStartedAt, to: nil)
            if !verdict.directed { return }
        }
        possibleBargeIn = false
        Log.voice.info("Barge-in: stopped speaking")
        cancelCurrentTurn()
        phase = .listening
    }

    /// Tapping the core: wake up, or (already awake) listen afresh. It never puts Kyora to sleep —
    /// that used to silence the microphone for anyone tapping the ▷ core to talk.
    func coreTapped() {
        if !isAwake {
            wake(source: .button)
            return
        }
        lastInteraction = Date()
        speech.stop()
        if micMuted { setMicMuted(false) } else { speechInput.ensureListening(restart: true) }
        voiceNote = ""
        Log.voice.info("Core tapped: listening afresh")
    }

    // MARK: Toggles

    func setMicMuted(_ muted: Bool) {
        if !muted { userAskedToListen = true }
        micMuted = muted
        records.setSetting("micMuted", muted ? "1" : "0")
        if muted { speechInput.stop() } else { speechInput.ensureListening() }
        PresenceManager.shared.refresh()
    }

    func setVoiceMuted(_ muted: Bool) {
        voiceMuted = muted
        speech.muted = muted
        if muted { speech.stop() }
        records.setSetting("voiceMuted", muted ? "1" : "0")
    }

    func setSpaceOpen(_ open: Bool) {
        withAnimation(.easeInOut(duration: 0.45)) { spaceOpen = open }
        if !open && handTrackingEnabled { Task { await setHandTracking(false) } }
    }

    func setHandTracking(_ on: Bool) async {
        handTrackingEnabled = on
        if on { await hands.start() } else { hands.stop() }
        if on && !hands.isRunning { handTrackingEnabled = false }
    }

    /// The HUD's animations rest while typing and while a video is made (the GPU is busy).
    var hudPaused: Bool { typing || VideoStudio.shared.isWorking }

    /// Whether this side panel is the one showing (a method: an optional enum compared with
    /// `==` and a dot-member is slow to type-check under Swift Playground's limit).
    func isPanelOpen(_ panel: Panel) -> Bool {
        guard let open = activePanel else { return false }
        return open == panel
    }

    /// Opens the panel, or closes it when it is already showing.
    func togglePanel(_ panel: Panel) {
        showPanel(isPanelOpen(panel) ? nil : panel)
    }

    #if KYORA_CI
    /// Whether a message after the first `start` ones has this role and passes `test`.
    func hasMessage(after start: Int, role: ChatMessage.Role, _ test: (String) -> Bool) -> Bool {
        for m in messages.dropFirst(start) where m.role == role {
            if test(m.text) { return true }
        }
        return false
    }

    /// The text of the first message after the first `start` ones with this role.
    func messageText(after start: Int, role: ChatMessage.Role) -> String? {
        for m in messages.dropFirst(start) where m.role == role { return m.text }
        return nil
    }

    static func anyText(_ text: String) -> Bool { true }
    #endif

    func showPanel(_ panel: Panel?) {
        withAnimation(.spring(duration: 0.35)) { activePanel = panel }
    }

    func setLanguageMode(_ mode: LanguageMode) {
        languageMode = mode
        speechInput.languageMode = mode
        records.setSetting("languageMode", mode.rawValue)
        if mode == .korean { currentLanguage = .korean }
        if mode == .english { currentLanguage = .english }
    }

    func setEnglishVoice(_ voice: String) {
        englishVoice = voice
        speech.englishVoice = voice
        records.setSetting("voice", voice)
        // Installs from before the voice change lack some of the women's voices: fetch the small
        // files when one is chosen (the model is not loaded again).
        if KokoroEngine.isInstalled && KokoroEngine.missingVoices.contains(voice) {
            Task.detached(priority: .utility) { try? await KokoroEngine.shared.fetchMissingVoices() }
        }
    }

    /// Deep-Think on or off. Its model (gigabytes) is loaded only now, when it is switched on,
    /// and only when there is memory for it; until it is ready, Apple Intelligence answers.
    func setDeepThink(_ on: Bool) {
        guard on else {
            deepThinkEnabled = false
            return
        }
        if deepThink.isAvailable {
            deepThinkEnabled = true
            return
        }
        guard deepThink.isInstalled else { return }
        let ko: Bool = currentLanguage == .korean
        let needed: Int = ModelMemory.folderMB(JarvisPaths.models.appendingPathComponent("DeepThink", isDirectory: true)) * 5 / 4 + 400
        if let note = ModelMemory.shortfall(neededMB: needed, korean: ko) {
            deepThink.statusText = note
            appendMessage(.assistant, ko ? "심층 사고 모델을 켜지 못했습니다: " + note : "Deep-Think could not be switched on, sir. " + note,
                          language: currentLanguage)
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.deepThink.loadIfInstalled()
            self.deepThinkEnabled = self.deepThink.isAvailable
        }
    }

    func adjustSpeechRate(faster: Bool) {
        brain.adjustSpeechRate(faster: faster)
        speech.rate = max(0.7, min(1.35, speech.rate + (faster ? 0.1 : -0.1)))
        records.setSetting("speechRate", String(speech.rate))
    }

    // MARK: Messages

    /// Attach a tap-to-open button to Kyora's next reply.
    func offerLink(_ url: URL?, title: String) {
        guard let url else { return }
        pendingLink = ChatLink(url: url, title: title)
    }

    @discardableResult
    func appendMessage(_ role: ChatMessage.Role, _ text: String, language: DetectedLanguage, streaming: Bool = false,
                       attachments: [String] = []) -> UUID {
        var m = ChatMessage(role: role, text: text, language: language, isStreaming: streaming)
        m.attachmentNames = attachments
        if role == .assistant, let link = pendingLink {
            m.link = link
            pendingLink = nil
        }
        messages.append(m)
        if messages.count > 200 { messages.removeFirst(messages.count - 200) }
        return m.id
    }

    func updateMessage(_ id: UUID, text: String, streaming: Bool) {
        guard let i = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[i].text = text
        messages[i].isStreaming = streaming
    }

    // MARK: Hand gestures → 3D space

    private func handleHandEvents(_ events: [HandGestureEvent]) {
        guard spaceOpen, let view = scene.arView else { return }
        let size = view.bounds.size
        func point(_ p: Point2) -> CGPoint { CGPoint(x: p.x * size.width, y: p.y * size.height) }
        for e in events {
            switch e {
            case .pointer(let p):
                scene.reticle = point(p)
                scene.reticlePinching = false
                scene.hover(at: point(p))
            case .grabBegan(let p):
                scene.reticle = point(p)
                scene.reticlePinching = true
                _ = scene.beginDrag(at: point(p))
            case .grabMoved(let p):
                scene.reticle = point(p)
                scene.drag(to: point(p))
            case .grabEnded:
                scene.reticlePinching = false
                scene.endDrag()
            case .twoHandBegan:
                scene.beginTwoHandGesture()
            case .twoHandScale(let ratio):
                scene.twoHandGesture(scaleRatio: Float(ratio), rotationRadians: nil)
            case .twoHandRotate(let angle):
                scene.twoHandGesture(scaleRatio: nil, rotationRadians: Float(angle))
            case .twoHandEnded:
                scene.endTwoHandGesture()
            case .handsLost:
                scene.reticle = nil
                scene.endDrag()
            }
        }
    }

    // MARK: Diagnostics

    /// Logs whenever the main thread (UI, keyboard, speech callbacks) is blocked for long.
    private func startStallMonitor() {
        stallTimer?.invalidate()
        lastTick = CFAbsoluteTimeGetCurrent()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.stallTick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        stallTimer = timer
    }

    private func stallTick() {
        let now = CFAbsoluteTimeGetCurrent()
        let late = now - lastTick - 0.25
        lastTick = now
        if late > worstStall { worstStall = late }
        if late > 0.6 {
            let secs = String(format: "%.2f", late)
            let p: String = phase.rawValue
            let last: String = CrashLog.lastMainStep
            let other: String = CrashLog.lastBreadcrumb
            Log.agent.error("Main thread stalled for \(secs, privacy: .public)s (phase \(p, privacy: .public), last main-thread step: \(last, privacy: .public); last step anywhere: \(other, privacy: .public))")
            CrashLog.breadcrumb("main thread stalled \(secs)s", step: false)
        }
    }

    #if KYORA_CI
    /// CI: type into the real text field through UIKit (focus, keystrokes, Return) and report each step.
    private func runTypeTest(_ text: String) {
        Task { @MainActor [weak self] in await self?.typeTestSteps(text) }
    }

    /// The steps of `runTypeTest` (a method, not one long closure: Swift Playground's type checker
    /// has a memory limit per expression).
    private func typeTestSteps(_ text: String) async {
        try? await Task.sleep(nanoseconds: 5_000_000_000)
        guard let field = Self.findTextField() else {
            Log.agent.error("Type test: field=false")
            return
        }
        let window = field.window
        let center: CGPoint = field.convert(CGPoint(x: field.bounds.midX, y: field.bounds.midY), to: window)
        let hit: UIView? = window?.hitTest(center, with: nil)
        let tappable: Bool = hit.map { $0 === field || $0.isDescendant(of: field) } ?? false
        self.worstStall = 0   // count stalls while interacting, not during launch
        let focused: Bool = field.becomeFirstResponder()
        try? await Task.sleep(nanoseconds: 700_000_000)
        field.insertText(text)
        try? await Task.sleep(nanoseconds: 500_000_000)
        let typed: Bool = (field.text ?? "") == text
        _ = field.delegate?.textFieldShouldReturn?(field)
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        var submitted: Bool = self.messages.contains { $0.role == .user && $0.text == text }
        var method = "return key"
        if !submitted {
            field.sendActions(for: .editingDidEndOnExit)
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            submitted = self.messages.contains { $0.role == .user && $0.text == text }
            method = "end-on-exit"
        }
        let key: Bool = window?.isKeyWindow ?? false
        let hitName: String = hit.map { String(describing: type(of: $0)) } ?? "nil"
        let width = Int(field.bounds.width.rounded())
        Log.agent.info("Type test: field=true tappable=\(tappable, privacy: .public) hit=\(hitName, privacy: .public) keyWindow=\(key, privacy: .public) focused=\(focused, privacy: .public) typed=\(typed, privacy: .public) submitted=\(submitted, privacy: .public) via=\(method, privacy: .public) width=\(width, privacy: .public)")
        try? await Task.sleep(nanoseconds: 6_000_000_000)
        let worst = String(format: "%.2f", self.worstStall)
        Log.agent.info("Main thread: worst stall \(worst, privacy: .public)s")
    }

    /// CI: where to touch (window points = simulator screen points) for the real-touch test,
    /// every 2 s for a minute and a half (the layout moves while typing and when the 3D space opens).
    private func logTouchTargets() {
        Task { @MainActor in
            // Five minutes: the UI test's first tap can take well over a minute, and the
            // keyboard's keys must still be reported after it finally lands.
            for _ in 0..<150 {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                Self.logTouchTargetsOnce()
            }
        }
    }

    /// One line of touch targets (a function, not part of the Task closure: Swift Playground's
    /// type checker has a memory limit per expression).
    private static func logTouchTargetsOnce() {
        var fx = 0
        var fy = 0
        var width = 0
        var height = 0
        if let field = Self.findTextField(), let window = field.window {
            let middle: CGPoint = CGPoint(x: field.bounds.midX, y: field.bounds.midY)
            let f: CGPoint = field.convert(middle, to: window)
            fx = Int(f.x)
            fy = Int(f.y)
            width = Int(window.bounds.width)
            height = Int(window.bounds.height)
        }
        let t: CGRect = InputDiagnostics.shared.talkFrame
        let st: CGRect = InputDiagnostics.shared.statusFrame
        var keys: String = ""
        for name in ["h", "i", "send", "space", "language"] {
            if let r = KeyboardRouter.shared.keyFrames[name], KeyboardRouter.shared.visible {
                keys += " key_\(name)=\(Int(r.midX)),\(Int(r.midY))"
            }
        }
        let fieldPart: String = "field=\(fx),\(fy)"
        let talkPart: String = "talk=\(Int(t.midX)),\(Int(t.midY))"
        let statusPart: String = "status=\(Int(st.minX + 40)),\(Int(st.midY))"
        let windowPart: String = "window=\(width)x\(height)"
        let line: String = fieldPart + " " + talkPart + " " + statusPart + " " + windowPart + keys
        Log.agent.info("Touch targets: \(line, privacy: .public)")
    }

    /// CI: Kyora's own keyboard end to end — it appears for the chat field, types English and
    /// Korean (composed into syllables) through its keys' own code, sends; then the same in the
    /// studio's request field (the vibe-coding input).
    private func runKeyboardTest() {
        Task { @MainActor [weak self] in await self?.keyboardTestSteps() }
    }

    /// The steps of `runKeyboardTest` (a method, not one long closure: Swift Playground's type checker
    /// has a memory limit per expression).
    private func keyboardTestSteps() async {
        try? await Task.sleep(nanoseconds: 6_000_000_000)
        guard let field = Self.findTextField() else {
            Log.agent.error("Keyboard test: no text field")
            return
        }
        let router = KeyboardRouter.shared
        _ = field.becomeFirstResponder()
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        let shown: Bool = router.visible && router.targetID == "chat"
        router.setLayout(.english)
        for ch in "make a red cube" {
            if ch == " " { router.space() } else { router.press(ch) }
        }
        try? await Task.sleep(nanoseconds: 300_000_000)
        let typed: String = field.text ?? ""
        router.submit()
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        let sent: Bool = self.messages.contains { $0.role == .user && $0.text == "make a red cube" }
        Log.agent.info("Keyboard test: shown=\(shown, privacy: .public) typed='\(typed, privacy: .public)' sent=\(sent, privacy: .public)")
        // Korean, jamo by jamo, as the keys send them.
        router.setLayout(.korean)
        let korean = "파란 공 만들어"
        for key in KeyboardLayouts.jamoKeys(for: korean) {
            if key == " " { router.space() } else { router.press(key) }
        }
        try? await Task.sleep(nanoseconds: 300_000_000)
        let koreanTyped: String = field.text ?? ""
        router.submit()
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        let koreanSent: Bool = self.messages.contains { $0.role == .user && $0.text == korean }
        Log.agent.info("Keyboard test: korean='\(koreanTyped, privacy: .public)' ok=\(koreanTyped == korean, privacy: .public) sent=\(koreanSent, privacy: .public)")
        // The studio's request field (the panel focuses it under this test, as a tap would).
        self.showPanel(.studio)
        var waitedForStudio = 0
        while router.targetID != "studio" && waitedForStudio < 50 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            waitedForStudio += 1
        }
        var studioFocused: Bool = router.targetID == "studio"
        if !studioFocused, let studioField = Self.findResponder(identifier: "studio-request") {
            studioFocused = studioField.becomeFirstResponder()
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        try? await Task.sleep(nanoseconds: 500_000_000)
        let studioTarget: Bool = router.targetID == "studio" && router.visible
        let before: Int = StudioController.shared.active?.requests.count ?? 0
        router.setLayout(.english)
        for ch in "make a snake game" {
            if ch == " " { router.space() } else { router.press(ch) }
        }
        router.submit()
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        let after: Int = StudioController.shared.active?.requests.count ?? 0
        Log.agent.info("Keyboard test: studio focused=\(studioFocused, privacy: .public) target=\(studioTarget, privacy: .public) queued=\(after > before, privacy: .public)")
    }

    /// A view (text field or text view) by its accessibility identifier, in any window.
    static func findResponder(identifier: String) -> UIView? {
        func search(_ view: UIView) -> UIView? {
            if view.accessibilityIdentifier == identifier, view.canBecomeFirstResponder { return view }
            for sub in view.subviews { if let found = search(sub) { return found } }
            return nil
        }
        for scene in UIApplication.shared.connectedScenes {
            guard let ws = scene as? UIWindowScene else { continue }
            for window in ws.windows {
                if let found = search(window) { return found }
            }
        }
        return nil
    }

    static func findTextField() -> UITextField? {
        func search(_ view: UIView) -> UITextField? {
            if let f = view as? UITextField, !f.isHidden, f.isUserInteractionEnabled { return f }
            for sub in view.subviews { if let f = search(sub) { return f } }
            return nil
        }
        for scene in UIApplication.shared.connectedScenes {
            guard let ws = scene as? UIWindowScene else { continue }
            for window in ws.windows {
                if let f = search(window) { return f }
            }
        }
        return nil
    }

    /// CI: feed recognised speech through the same gate as the microphone: a command, Kyora's own
    /// echo, and a command addressed by name while asleep.
    private func runVoiceTest(_ text: String) {
        Task { @MainActor [weak self] in await self?.voiceTestSteps(text) }
    }

    /// The steps of `runVoiceTest` (a method, not one long closure: Swift Playground's type checker
    /// has a memory limit per expression).
    private func voiceTestSteps(_ text: String) async {
        try? await Task.sleep(nanoseconds: 16_000_000_000)
        if !self.isAwake { self.wake(source: .button, speak: false) }
        self.speechInput.mode = .conversation
        // Like a person, let Kyora finish its sentence first (at most 15 s).
        var waited = 0
        while (self.speech.isSpeaking || self.busy) && waited < 150 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            waited += 1
        }
        try? await Task.sleep(nanoseconds: 800_000_000)
        self.speechInput.simulateHeard(text, language: .english)
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        let heard: Bool = self.messages.contains { $0.role == .user && $0.text == text }
        Log.agent.info("Voice test: command delivered=\(heard, privacy: .public)")
        // Talking over Kyora with a different sentence is the user, not an echo.
        self.speech.stop()
        let talk = "The forecast for tomorrow is cloudy with light rain, sir."
        self.speech.speak(talk, language: .english)
        try? await Task.sleep(nanoseconds: 400_000_000)
        let over = "make a green cone"
        let speakingThen: Bool = self.speech.isSpeaking
        self.speechInput.simulateHeard(over, language: .english)
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        let overHeard: Bool = self.messages.contains { $0.role == .user && $0.text == over }
        Log.agent.info("Voice test: command while speaking delivered=\(overHeard, privacy: .public) (speaking=\(speakingThen, privacy: .public))")
        waited = 0
        while (self.speech.isSpeaking || self.busy) && waited < 150 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            waited += 1
        }
        // Kyora's own words coming back through the microphone must be ignored.
        let echo = "I have finished the task you asked for, sir."
        self.speech.speak(echo, language: .english)
        try? await Task.sleep(nanoseconds: 300_000_000)
        let before = self.messages.count
        self.speechInput.simulateHeard(echo, language: .english)
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        let echoIgnored: Bool = !self.messages.dropFirst(before).contains { $0.role == .user }
        Log.agent.info("Voice test: echo ignored=\(echoIgnored, privacy: .public)")
        self.speech.stop()
        // Asleep, "Kyora, …" still works.
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        self.sleep()
        let named = "Kyora open the 3D space"
        self.speechInput.simulateHeard(named, language: .english)
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        let woke: Bool = self.isAwake && self.spaceOpen
        Log.agent.info("Voice test: named command while asleep=\(woke, privacy: .public)")
    }

    /// CI: talking to Kyora vs to someone else. Speech to other people is set aside, commands are
    /// carried out, "I was talking to you" replays what was set aside (and is remembered), and
    /// "I wasn't talking to you" stops Kyora.
    private func runAddresseeTest() {
        Task { @MainActor [weak self] in await self?.addresseeTestSteps() }
    }

    /// The steps of `runAddresseeTest` (a method, not one long closure: Swift Playground's type checker
    /// has a memory limit per expression).
    private func addresseeTestSteps() async {
        try? await Task.sleep(nanoseconds: 14_000_000_000)
        if !self.isAwake { self.wake(source: .button, speak: false) }
        self.speechInput.mode = .conversation
        await self.waitUntilQuiet(16)
        let korean = await self.testHeard("민수야 밥 먹었어?")
        Log.agent.info("Addressee test: korean name ignored=\(!korean, privacy: .public)")
        let english = await self.testHeard("Mom, I'll be home late tonight")
        Log.agent.info("Addressee test: english title ignored=\(!english, privacy: .public)")
        let chat = await self.testHeard("haha did you see that, it was so funny")
        Log.agent.info("Addressee test: small talk ignored=\(!chat, privacy: .public)")
        let command = await self.testHeard("make a green cone")
        Log.agent.info("Addressee test: command delivered=\(command, privacy: .public)")
        await self.waitUntilQuiet(16)
        let plain = await self.testHeard("I'm home")
        Log.agent.info("Addressee test: plain remark ignored=\(!plain, privacy: .public)")
        let before = self.messages.count
        self.speechInput.simulateHeard("I was talking to you", language: .english)
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        let replayed: Bool = hasMessage(after: before, role: .user) { (t: String) -> Bool in t == "I'm home" }
        Log.agent.info("Addressee test: correction replayed=\(replayed, privacy: .public)")
        await self.waitUntilQuiet(16)
        let remembered = await self.testHeard("I'm home")
        Log.agent.info("Addressee test: correction remembered=\(remembered, privacy: .public)")
        let named = await self.testHeard("Kyora, I'm bored")
        Log.agent.info("Addressee test: named delivered=\(named, privacy: .public)")
        await self.waitUntilQuiet(2)
        let request = await self.testHeard("tell me about the weather tomorrow")
        let n0 = self.messages.count
        self.speechInput.simulateHeard("I wasn't talking to you", language: .english)
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        let stopped: Bool = hasMessage(after: n0, role: .assistant) { (t: String) -> Bool in
            t.contains("stay out of it") || t.contains("끼어들지")
        }
        Log.agent.info("Addressee test: not-for-me handled=\(stopped, privacy: .public) (request delivered=\(request, privacy: .public))")
        let corrections: Int = self.addressee.correctionCount
        // Later CI phases start from the default model.
        self.addressee.resetLearning()
        Log.agent.info("Addressee test: done corrections=\(corrections, privacy: .public)")
    }

    /// CI: wait until Kyora has been silent (and awake) for `seconds`, at most 40 s.
    private func waitUntilQuiet(_ seconds: Double) async {
        var waited: Double = 0
        while waited < 40 {
            let silent: Bool = !speech.isSpeaking && !busy && speech.secondsSinceSpeechEnded >= seconds
            if silent && Date().timeIntervalSince(wokeAt) >= seconds { return }
            try? await Task.sleep(nanoseconds: 250_000_000)
            waited += 0.25
        }
    }

    /// CI: hear `text` as if spoken; true when it reached Kyora as a request.
    private func testHeard(_ text: String) async -> Bool {
        let before = messages.count
        let language: DetectedLanguage = Hangul.hangulRatio(text) > 0.2 ? .korean : .english
        speechInput.simulateHeard(text, language: language)
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        return hasMessage(after: before, role: .user) { (t: String) -> Bool in t == text }
    }

    /// CI: real speech recognition. A sentence spoken by the system voice is fed to the
    /// recognisers in place of the microphone; it must come out as a command that runs.
    private func runAudioTest(_ text: String) {
        Task { @MainActor [weak self] in await self?.audioTestSteps(text) }
    }

    /// The steps of `runAudioTest` (a method, not one long closure: Swift Playground's type checker
    /// has a memory limit per expression).
    private func audioTestSteps(_ text: String) async {
        try? await Task.sleep(nanoseconds: 6_000_000_000)
        if !self.isAwake { self.wake(source: .button, speak: false) }
        self.speechInput.mode = .conversation
        guard await self.speechInput.startFeedOnly() else {
            Log.agent.info("Audio test: recognition not authorised here")
            return
        }
        self.speechInput.onTestHeard = { heard in
            Log.agent.info("Audio test: the recognisers heard '\(heard, privacy: .public)'")
        }
        let clip = await AudioTestSupport.microphoneLikeClip(text, language: .english)
        let secs = String(format: "%.1f", clip.speechSeconds)
        Log.agent.info("Audio test: rendered \(secs, privacy: .public)s of speech in \(clip.buffers.count, privacy: .public) buffers")
        // Room noise first, as a live microphone would give, so the recognisers settle.
        let quiet = await AudioTestSupport.microphoneLikeClip("", language: .english, quietSeconds: 3)
        await self.speechInput.feedTestAudio(quiet.buffers)
        let before = self.messages.count
        let fed = Date()
        await self.speechInput.feedTestAudio(clip.buffers)
        let feedSecs = String(format: "%.1f", Date().timeIntervalSince(fed))
        Log.agent.info("Audio test: fed the speech in \(feedSecs, privacy: .public)s")
        var waited = 0
        while waited < 120 && !hasMessage(after: before, role: .user, Self.anyText) {
            try? await Task.sleep(nanoseconds: 100_000_000)
            waited += 1
        }
        let heard: String = messageText(after: before, role: .user) ?? ""
        let lastWord: Substring? = text.split(separator: " ").last
        let key: String = lastWord.map { (w: Substring) -> String in String(w).lowercased() } ?? text
        let delivered: Bool = heard.lowercased().contains(key)
        Log.agent.info("Audio test: recognised '\(heard, privacy: .public)' delivered=\(delivered, privacy: .public)")
    }

    /// CI: the studio end to end, driven like a user — a typed request builds a product that is
    /// checked in WebKit and served on the local link; a stacked adjustment rebuilds it; it is
    /// exported as a Windows program.
    private func runStudioTest(_ text: String) {
        Task { @MainActor [weak self] in await self?.studioTestSteps(text) }
    }

    /// The steps of `runStudioTest` (a method, not one long closure: Swift Playground's type checker
    /// has a memory limit per expression).
    private func studioTestSteps(_ text: String) async {
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        let studio = StudioController.shared
        let ws = studio.newWorkspace("CI \(Int(Date().timeIntervalSince1970) % 100000)")
        self.submit(text, modality: .text)
        let first = await Self.waitForRequest(studio, ws.id, index: 0)
        let link: URL? = studio.shareLink
        var served = false
        if let link, let (data, response) = try? await URLSession.shared.data(from: link) {
            let code: Int = (response as? HTTPURLResponse)?.statusCode ?? 0
            served = code == 200 && String(decoding: data, as: UTF8.self).lowercased().contains("<html")
        }
        let status1: String = first?.status.rawValue ?? "none"
        let linkText: String = link?.absoluteString ?? "none"
        let panelOpen: Bool = self.activePanel == .studio
        Log.agent.info("Studio test: status=\(status1, privacy: .public) version=\(first?.version ?? 0, privacy: .public) panel=\(panelOpen, privacy: .public) served=\(served, privacy: .public) link=\(linkText, privacy: .public)")
        Log.agent.info("Studio test: checks \((first?.checks ?? []).joined(separator: " | "), privacy: .public)")
        // A stacked adjustment, said the way a user would while the studio is open.
        self.submit("make the snake faster and add a timer", modality: .text)
        let second = await Self.waitForRequest(studio, ws.id, index: 1)
        let status2: String = second?.status.rawValue ?? "none"
        let config: String = (try? studio.store.files(ws.id).readText("/config.js")) ?? ""
        let adjusted: Bool = config.contains("\"timer\": true") && config.contains("\"speed\": 1.")
        Log.agent.info("Studio test: adjustment status=\(status2, privacy: .public) version=\(second?.version ?? 0, privacy: .public) applied=\(adjusted, privacy: .public)")
        await studio.deliver(as: "exe")
        let exeBytes: Int = studio.delivery.flatMap { try? Data(contentsOf: $0.url).count } ?? 0
        let starts: Bool = studio.delivery.flatMap { try? Data(contentsOf: $0.url).prefix(2) } == Data("MZ".utf8)
        Log.agent.info("Studio test: exe=\(studio.delivery?.title ?? "none", privacy: .public) bytes=\(exeBytes, privacy: .public) windowsProgram=\(starts, privacy: .public)")
    }

    private static func waitForRequest(_ studio: StudioController, _ id: String, index: Int) async -> WorkRequest? {
        for _ in 0..<600 {
            let requests: [WorkRequest] = studio.store.workspace(id)?.requests ?? []
            if requests.count > index {
                let r: WorkRequest = requests[index]
                if r.isFinished { return r }
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        let requests: [WorkRequest] = studio.store.workspace(id)?.requests ?? []
        return requests.count > index ? requests[index] : nil
    }

    #endif

    // MARK: Models

    func installKokoro() {
        kokoroStatus = "Downloading…"
        kokoroProgress = 0
        Task {
            do {
                try await KokoroEngine.shared.install { p in
                    Task { @MainActor in self.kokoroProgress = p }
                }
                kokoroProgress = nil
                await loadKokoroIfInstalled()
            } catch {
                kokoroProgress = nil
                kokoroStatus = "Failed: \(error.localizedDescription)"
            }
        }
    }

    func loadKokoroIfInstalled() async {
        guard KokoroEngine.isInstalled else {
            kokoroStatus = "Not installed (system voice in use)"
            return
        }
        if await KokoroEngine.shared.isReady {
            speech.setKokoroReady(true)
            return
        }
        // The model, its pronunciation dictionaries and the G2P models need room to load.
        if let note = ModelMemory.shortfall(neededMB: 700, korean: currentLanguage == .korean) {
            kokoroStatus = note + " — system voice in use"
            Log.voice.error("Kokoro not loaded: \(note, privacy: .public)")
            return
        }
        do {
            try await KokoroEngine.shared.load()
            speech.setKokoroReady(true)
            kokoroStatus = "Ready — \(englishVoice)"
        } catch {
            speech.setKokoroReady(false)
            kokoroStatus = "Load failed: \(error.localizedDescription)"
        }
    }

    // MARK: Workflows

    func resumeInterruptedWorkflow() async -> Bool {
        guard let wf = interruptedWorkflow else { return false }
        interruptedWorkflow = nil
        await orchestrator.resume(wf)
        return true
    }

    // MARK: Neural lattice (visualisation + background activity)

    /// The lattice runs on its own serial queue: its work never competes with touches, the
    /// keyboard and speech callbacks on the main thread.
    private func startLatticeLoop() {
        latticeTask?.cancel()
        let lattice = self.lattice
        let queue = latticeQueue
        latticeTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self else { return }
                await self.latticeTick(lattice, queue)
            }
        }
    }

    /// One step of the lattice (a method, not part of the Task closure: Swift Playground's type
    /// checker has a memory limit per expression).
    private func latticeTick(_ lattice: LatticeSimulator, _ queue: DispatchQueue) async {
        // Typing or speaking: the lattice waits (the screen and the voice come first).
        if typing || speech.isSpeaking { return }
        let budget = brain.hypothalamus.budget(for: DeviceState.body())
        let showing: Bool = isPanelOpen(.brain)
        let cap: Int = showing ? 60_000 : 4_000
        let events: Int = min(budget.latticeEventsPerTick, cap)
        guard events > 0 else { return }
        let stats: LatticeTickStats = await withCheckedContinuation { (c: CheckedContinuation<LatticeTickStats, Never>) in
            queue.async { c.resume(returning: lattice.step(eventBudget: events, synapsesPerSpike: 48)) }
        }
        if showing && isPanelOpen(.brain) {
            latticeStats = stats
            latticeSample = stats.sample
        }
    }

    func stimulateLattice(_ ids: [NeuronID]) {
        let lattice = self.lattice
        latticeQueue.async { lattice.inject(ids) }
    }

    func saveBrain() {
        // When the saved brain was not loaded this time (its start-up step was switched off),
        // never overwrite it with this fresh one: the learned brain stays on disk.
        if !StartupGuard.isDisabled("brain memory") { try? brain.save(to: JarvisPaths.brain) }
        if let data = try? JSONEncoder().encode(timeEstimator), let s = String(data: data, encoding: .utf8) {
            records.setSetting("timeEstimator", s)
        }
    }

    /// Refine the heuristic language detection with Apple's NaturalLanguage framework.
    func detectLanguage(_ text: String) -> DetectedLanguage {
        let core = LanguageDetector.detect(text, previous: currentLanguage)
        if core.confidence >= 0.6 { return core.language }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.korean, .english]
        recognizer.processString(text)
        switch recognizer.dominantLanguage {
        case .korean?: return .korean
        case .english?: return .english
        default: return core.language
        }
    }

    // MARK: Observation (written out instead of the @Observable macro, which made the
    // compiler expand every property: too slow for Swift Playground on the iPad)
    private let _observationRegistrar = ObservationRegistrar()
    nonisolated func access<Member>(keyPath: KeyPath<JarvisController, Member>) {
        _observationRegistrar.access(self, keyPath: keyPath)
    }
    nonisolated func withMutation<Member, MutationResult>(keyPath: KeyPath<JarvisController, Member>, _ mutation: () throws -> MutationResult) rethrows -> MutationResult {
        try _observationRegistrar.withMutation(of: self, keyPath: keyPath, mutation)
    }
}

extension JarvisController: Observation.Observable {}
