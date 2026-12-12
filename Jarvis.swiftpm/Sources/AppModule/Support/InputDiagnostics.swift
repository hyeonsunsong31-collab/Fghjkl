import KyoraCore
import Foundation
import UIKit
import Observation
import os

/// Which build of Kyora is running. Shown in the HUD, the input check and the self-check, so
/// it is plain whether the iPad runs the latest code (Swift Playground can keep an older copy
/// of a project with the same name).
enum BuildInfo {
    static let version = "2026.12.12-c"
    static var label: String { "BUILD " + version }
}

/// A live record of the input side — keyboard, text field, microphone, recogniser — that
/// anyone can read on the device itself: tap the status line under the chat (the input check),
/// or open Files › Kyora › Logs › input.txt. Events only: never the user's words.
@MainActor
final class InputDiagnostics {
    static let shared = InputDiagnostics()

    struct Event: Identifiable, Equatable {
        let id = UUID()
        let time: Date
        let text: String
    }

    private(set) var events: [Event] {
        get { access(keyPath: \.events); return _events }
        set { withMutation(keyPath: \.events) { _events = newValue } }
    }
    private var _events: [Event] = []
    /// The text field's size in its window (points), "—" until it is laid out.
    var fieldSize: String {
        get { access(keyPath: \.fieldSize); return _fieldSize }
        set { withMutation(keyPath: \.fieldSize) { _fieldSize = newValue } }
    }
    private var _fieldSize: String = "—"
    /// The keyboard's frame in the app's window, "hidden" while it is down.
    var keyboard: String {
        get { access(keyPath: \.keyboard); return _keyboard }
        set { withMutation(keyPath: \.keyboard) { _keyboard = newValue } }
    }
    private var _keyboard: String = "hidden"
    /// How far the content was lifted above a keyboard the host did not make room for.
    var keyboardLift: CGFloat {
        get { access(keyPath: \.keyboardLift); return _keyboardLift }
        set { withMutation(keyPath: \.keyboardLift) { _keyboardLift = newValue } }
    }
    private var _keyboardLift: CGFloat = 0
    /// When words were last recognised (partial or final).
    var lastWords: Date? {
        get { access(keyPath: \.lastWords); return _lastWords }
        set { withMutation(keyPath: \.lastWords) { _lastWords = newValue } }
    }
    private var _lastWords: Date?
    /// The last recognition or microphone error.
    var lastError: String {
        get { access(keyPath: \.lastError); return _lastError }
        set { withMutation(keyPath: \.lastError) { _lastError = newValue } }
    }
    private var _lastError: String = ""
    /// Where the TALK button and the status line are (window points), for the CI touch test.
    var talkFrame: CGRect = .zero
    var statusFrame: CGRect = .zero

    private let fileURL: URL = JarvisPaths.logs.appendingPathComponent("input.txt")
    private var pendingLines: [String] = []
    private var flushScheduled = false
    private let stampFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    private init() {
        rotateIfLarge()
        note("Launch · \(BuildInfo.label) · iOS \(UIDevice.current.systemVersion) · \(UIDevice.current.model)")
    }

    /// Record one input event (shown in the input check, written to Logs/input.txt).
    func note(_ text: String) {
        Log.agent.info("Input event: \(text, privacy: .public)")
        let now = Date()
        events.append(Event(time: now, text: text))
        if events.count > 120 { events.removeFirst(events.count - 120) }
        pendingLines.append("[\(stampFormat.string(from: now))] \(text)")
        scheduleFlush()
    }

    func stamp(_ date: Date) -> String { stampFormat.string(from: date) }

    /// The text field was laid out (it must be wide enough to tap).
    func fieldLaidOut(_ size: CGSize) {
        let w = Int(size.width.rounded())
        let h = Int(size.height.rounded())
        let text = "\(w)×\(h) pt"
        fieldSize = w < 60 ? text + " (too narrow)" : text
        note("Text field laid out: " + fieldSize)
        Log.agent.info("Input: field size \(w, privacy: .public)x\(h, privacy: .public)")
    }

    /// Everything in the input check as plain text (to copy or share), with the recogniser's and
    /// the microphone's state given by the caller.
    func report(recogniser: String, microphone: String) -> String {
        let lift: String = keyboardLift > 0 ? " · lifted \(Int(keyboardLift)) pt" : ""
        let words: String = lastWords.map { stamp($0) } ?? "none yet"
        var lines: [String] = [BuildInfo.label,
                               "Text field: " + fieldSize,
                               "Keyboard: " + keyboard + lift,
                               "Recogniser: " + recogniser,
                               "Microphone: " + microphone,
                               "Last words: " + words,
                               "Last error: " + (lastError.isEmpty ? "none" : lastError)]
        lines.append("")
        lines += events.suffix(40).map { "[\(stamp($0.time))] \($0.text)" }
        return lines.joined(separator: "\n")
    }

    // Writes are batched (at most a few a second) and done off the main thread.
    private func scheduleFlush() {
        guard !flushScheduled else { return }
        flushScheduled = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            self?.flush()
        }
    }

    private func flush() {
        flushScheduled = false
        let lines = pendingLines
        pendingLines = []
        guard !lines.isEmpty else { return }
        let url: URL = fileURL
        let data = Data((lines.joined(separator: "\n") + "\n").utf8)
        DispatchQueue.global(qos: .utility).async {
            if let handle = try? FileHandle(forWritingTo: url) {
                // The throwing calls: the old ones raise an Objective-C exception (a crash) on I/O errors.
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
                try? handle.close()
            } else {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    private func rotateIfLarge() {
        let url = fileURL
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
        guard size > 400_000 else { return }
        let old = url.deletingLastPathComponent().appendingPathComponent("input-previous.txt")
        try? FileManager.default.removeItem(at: old)
        try? FileManager.default.moveItem(at: url, to: old)
    }

    // MARK: Observation (written out instead of the @Observable macro, which made the
    // compiler expand every property: too slow for Swift Playground on the iPad)
    private let _observationRegistrar = ObservationRegistrar()
    nonisolated func access<Member>(keyPath: KeyPath<InputDiagnostics, Member>) {
        _observationRegistrar.access(self, keyPath: keyPath)
    }
    nonisolated func withMutation<Member, MutationResult>(keyPath: KeyPath<InputDiagnostics, Member>, _ mutation: () throws -> MutationResult) rethrows -> MutationResult {
        try _observationRegistrar.withMutation(of: self, keyPath: keyPath, mutation)
    }
}

extension InputDiagnostics: Observation.Observable {}

/// Where the keyboard is, measured from the keyboard notifications. Used to keep the chat above
/// the keyboard even when the host (a Swift Playground preview, say) does not shrink the app for it.
@MainActor
final class KeyboardWatcher {
    static let shared = KeyboardWatcher()

    /// The keyboard's frame in the app window's coordinates; nil while it is hidden.
    private(set) var frameInWindow: CGRect? {
        get { access(keyPath: \.frameInWindow); return _frameInWindow }
        set { withMutation(keyPath: \.frameInWindow) { _frameInWindow = newValue } }
    }
    private var _frameInWindow: CGRect?
    /// The keyboard has stopped moving (the host has had time to make room for it).
    private(set) var settled: Bool {
        get { access(keyPath: \.settled); return _settled }
        set { withMutation(keyPath: \.settled) { _settled = newValue } }
    }
    private var _settled: Bool = false
    /// How far to lift the content: the keyboard has covered it for a while (not just for the
    /// moment while the keyboard and the layout are both moving).
    private(set) var lift: CGFloat {
        get { access(keyPath: \.lift); return _lift }
        set { withMutation(keyPath: \.lift) { _lift = newValue } }
    }
    private var _lift: CGFloat = 0
    private var latestOverlap: CGFloat = 0
    private var liftTask: Task<Void, Never>?
    weak var window: UIWindow?
    private var observers: [NSObjectProtocol] = []
    private var settleTask: Task<Void, Never>?

    func start(window: UIWindow) {
        self.window = window
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main) { note in
            let end: CGRect = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue ?? .zero
            MainActor.assumeIsolated { KeyboardWatcher.shared.update(screenFrame: end) }
        })
        observers.append(center.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { KeyboardWatcher.shared.update(screenFrame: .zero) }
        })
    }

    private func update(screenFrame: CGRect) {
        settled = false
        settleTask?.cancel()
        settleTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled else { return }
            KeyboardWatcher.shared.settled = true
        }
        guard let window, !screenFrame.isEmpty else {
            if frameInWindow != nil {
                frameInWindow = nil
                InputDiagnostics.shared.keyboard = "hidden"
                InputDiagnostics.shared.note("Keyboard: hidden")
            }
            liftTask?.cancel()
            if lift != 0 { lift = 0 }
            InputDiagnostics.shared.keyboardLift = 0
            return
        }
        // Keyboard frames are in the screen's coordinates; the app's window may not fill the screen.
        let space: UICoordinateSpace = window.windowScene?.screen.coordinateSpace ?? window
        let local: CGRect = window.convert(screenFrame, from: space)
        let visible: CGRect = local.intersection(window.bounds)
        // A hardware keyboard leaves only a small bar (or nothing) on screen.
        guard !visible.isNull, visible.height > 1 else {
            if frameInWindow != nil { frameInWindow = nil }
            InputDiagnostics.shared.keyboard = "hidden (hardware keyboard?)"
            return
        }
        frameInWindow = visible
        // The system keyboard works here: Kyora's own keyboard is not needed.
        if visible.height > 120 { KeyboardRouter.shared.systemKeyboardAppeared() }
        let text = "top \(Int(visible.minY)) of \(Int(window.bounds.height)) pt, height \(Int(visible.height))"
        if InputDiagnostics.shared.keyboard != text {
            InputDiagnostics.shared.keyboard = text
            InputDiagnostics.shared.note("Keyboard: " + text)
        }
    }

    /// The overlap measured by the layout just now; the lift follows once it has lasted 0.6 s.
    func noteOverlap(_ overlap: CGFloat) {
        latestOverlap = overlap
        liftTask?.cancel()
        guard overlap > 20 else {
            if lift != 0 { lift = 0 }
            return
        }
        liftTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            let watcher = KeyboardWatcher.shared
            let value: CGFloat = watcher.latestOverlap
            guard value > 20, watcher.frameInWindow != nil, value != watcher.lift else { return }
            watcher.lift = value
            InputDiagnostics.shared.keyboardLift = value
            InputDiagnostics.shared.note("Keyboard covered the app: content lifted \(Int(value)) pt")
        }
    }

    /// A real on-screen keyboard is showing (not just the bar a hardware keyboard leaves).
    var softwareKeyboardShown: Bool { (frameInWindow?.height ?? 0) > 120 }

    /// How much of `contentFrame` (window coordinates) the keyboard still covers.
    func overlap(with contentFrame: CGRect) -> CGFloat {
        guard settled, let kb = frameInWindow else { return 0 }
        guard kb.minX < contentFrame.maxX, kb.maxX > contentFrame.minX else { return 0 }
        return max(0, contentFrame.maxY - kb.minY)
    }

    // MARK: Observation (written out instead of the @Observable macro, which made the
    // compiler expand every property: too slow for Swift Playground on the iPad)
    private let _observationRegistrar = ObservationRegistrar()
    nonisolated func access<Member>(keyPath: KeyPath<KeyboardWatcher, Member>) {
        _observationRegistrar.access(self, keyPath: keyPath)
    }
    nonisolated func withMutation<Member, MutationResult>(keyPath: KeyPath<KeyboardWatcher, Member>, _ mutation: () throws -> MutationResult) rethrows -> MutationResult {
        try _observationRegistrar.withMutation(of: self, keyPath: keyPath, mutation)
    }
}

extension KeyboardWatcher: Observation.Observable {}
