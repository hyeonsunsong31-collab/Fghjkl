import KyoraCore
import Observation
@preconcurrency import AVFoundation
import CoreImage
import UIKit
import os

/// Kyora's eyes during a conversation: the live camera, understood on device every moment.
/// The latest scene goes into every turn's context, so anything about what is in view can be
/// asked ("what am I holding?", "read this", "how many fingers?", "what colour is my shirt?").
@MainActor
final class CameraVisionService {
    var isOn: Bool {
        get { access(keyPath: \.isOn); return _isOn }
        set { withMutation(keyPath: \.isOn) { _isOn = newValue } }
    }
    private var _isOn: Bool = false
    var usingBackCamera: Bool {
        get { access(keyPath: \.usingBackCamera); return _usingBackCamera }
        set { withMutation(keyPath: \.usingBackCamera) { _usingBackCamera = newValue } }
    }
    private var _usingBackCamera: Bool = false
    /// The latest understanding of the view (refreshed about every 1.5 s).
    var latest: SceneSummary? {
        get { access(keyPath: \.latest); return _latest }
        set { withMutation(keyPath: \.latest) { _latest = newValue } }
    }
    private var _latest: SceneSummary?
    /// One-line live caption for the camera window.
    var caption: String {
        get { access(keyPath: \.caption); return _caption }
        set { withMutation(keyPath: \.caption) { _caption = newValue } }
    }
    private var _caption: String = ""
    var status: String {
        get { access(keyPath: \.status); return _status }
        set { withMutation(keyPath: \.status) { _status = newValue } }
    }
    private var _status: String = ""
    private(set) var cameraDenied: Bool {
        get { access(keyPath: \.cameraDenied); return _cameraDenied }
        set { withMutation(keyPath: \.cameraDenied) { _cameraDenied = newValue } }
    }
    private var _cameraDenied: Bool = false
    var windowCollapsed: Bool {
        get { access(keyPath: \.windowCollapsed); return _windowCollapsed }
        set { withMutation(keyPath: \.windowCollapsed) { _windowCollapsed = newValue } }
    }
    private var _windowCollapsed: Bool = false

    private let analyzer = FrameAnalyzer()

    func start() async -> Bool {
        if isOn { return true }
        analyzer.onScene = { @Sendable [weak self] summary in
            Task { @MainActor in self?.receive(summary) }
        }
        let analyzer = self.analyzer
        let ok = await CameraHub.shared.subscribe("vision") { @Sendable buffer in analyzer.offer(buffer) }
        guard ok else {
            let denied: Bool = AVCaptureDevice.authorizationStatus(for: .video) == .denied
            cameraDenied = denied
            status = denied ? "Camera permission is off (Settings › Privacy & Security › Camera)" : "No camera available"
            Log.agent.error("Vision: camera did not start (\(self.status, privacy: .public))")
            return false
        }
        isOn = true
        usingBackCamera = CameraHub.shared.position == .back
        status = ""
        Log.agent.info("Vision: camera on (\(self.usingBackCamera ? "back" : "front", privacy: .public))")
        return true
    }

    /// Why the camera is not on, in the user's language.
    func whyNotOn(korean: Bool) -> String {
        if status.isEmpty { return korean ? "카메라를 켤 수 없습니다." : "I couldn't open the camera, sir." }
        if cameraDenied {
            return korean ? "카메라 권한이 꺼져 있습니다. 설정 › 개인정보 보호 및 보안 › 카메라에서 허용해 주십시오."
                          : "Camera permission is off, sir. Please allow it in Settings › Privacy & Security › Camera."
        }
        return korean ? "이 기기에서 사용할 수 있는 카메라가 없습니다." : "There's no camera available here, sir."
    }

    func stop() {
        guard isOn else { return }
        CameraHub.shared.unsubscribe("vision")
        isOn = false
        caption = ""
        Log.agent.info("Vision: camera off")
    }

    /// Switch cameras ("front", "back" or "toggle"). Hand tracking needs the front camera.
    func switchCamera(_ request: String?, handTracking: Bool, korean: Bool) async -> (Bool, String) {
        let wantBack: Bool
        switch request {
        case "back": wantBack = true
        case "front": wantBack = false
        default: wantBack = CameraHub.shared.position != .back
        }
        if wantBack && handTracking {
            return (false, korean ? "손 인식은 전면 카메라가 필요합니다. 손 인식을 끄면 후면 카메라를 쓸 수 있습니다."
                                  : "Hand tracking needs the front camera, sir. Turn it off to use the back camera.")
        }
        if !isOn { _ = await start() }
        let ok = await CameraHub.shared.use(wantBack ? .back : .front)
        usingBackCamera = CameraHub.shared.position == .back
        let name: String = usingBackCamera ? (korean ? "후면" : "back") : (korean ? "전면" : "front")
        return (ok, korean ? "\(name) 카메라로 보고 있습니다." : "Looking through the \(name) camera, sir.")
    }

    /// A full look right now (turning the camera on if needed).
    func describeNow() async -> SceneSummary? {
        if !isOn {
            guard await start() else { return nil }
        }
        let summary = await analyzer.next(timeout: 6)
        if let summary { receive(summary) }
        return summary
    }

    /// The current frame as a JPEG file (to attach to a message).
    func capturePhoto() async -> URL? {
        if !isOn {
            guard await start() else { return nil }
            _ = await analyzer.next(timeout: 4)
        }
        return await analyzer.jpegOfLatest()
    }

    private func receive(_ summary: SceneSummary) {
        latest = summary
        caption = summary.sentence(korean: JarvisController.shared.currentLanguage == .korean)
    }

    // MARK: Observation (written out instead of the @Observable macro, which made the
    // compiler expand every property: too slow for Swift Playground on the iPad)
    private let _observationRegistrar = ObservationRegistrar()
    nonisolated func access<Member>(keyPath: KeyPath<CameraVisionService, Member>) {
        _observationRegistrar.access(self, keyPath: keyPath)
    }
    nonisolated func withMutation<Member, MutationResult>(keyPath: KeyPath<CameraVisionService, Member>, _ mutation: () throws -> MutationResult) rethrows -> MutationResult {
        try _observationRegistrar.withMutation(of: self, keyPath: keyPath, mutation)
    }
}

extension CameraVisionService: Observation.Observable {}

/// Off the main thread: keeps the newest camera frame and analyses one every `interval` seconds
/// (or at once when someone is waiting for a fresh look).
final class FrameAnalyzer: @unchecked Sendable {
    var interval: Double = 1.5
    var onScene: (@Sendable (SceneSummary) -> Void)?

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "jarvis.vision", qos: .utility)
    private var latestBuffer: CVPixelBuffer?
    private var busy = false
    private var lastRun = Date.distantPast
    private var waiters: [Int: CheckedContinuation<SceneSummary?, Never>] = [:]
    private var nextTicket = 0

    func offer(_ sampleBuffer: CMSampleBuffer) {
        guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lock.lock()
        latestBuffer = pixels
        let due: Bool = !busy && (!waiters.isEmpty || Date().timeIntervalSince(lastRun) >= interval)
        if due {
            busy = true
            lastRun = Date()
        }
        lock.unlock()
        if due { analyze(pixels) }
    }

    private func analyze(_ pixels: CVPixelBuffer) {
        let holder = PixelHolder(pixels)
        queue.async {
            let summary = VisionEngine.analyze(pixelBuffer: holder.buffer, source: "camera")
            self.lock.lock()
            self.busy = false
            let waiting = Array(self.waiters.values)
            self.waiters.removeAll()
            self.lock.unlock()
            self.onScene?(summary)
            for w in waiting { w.resume(returning: summary) }
        }
    }

    /// The next analysis (started at once when idle and a frame exists); nil after `timeout`.
    func next(timeout: Double) async -> SceneSummary? {
        await withCheckedContinuation { (c: CheckedContinuation<SceneSummary?, Never>) in
            lock.lock()
            let ticket = nextTicket
            nextTicket += 1
            waiters[ticket] = c
            let startNow: Bool = !busy && latestBuffer != nil
            let pixels = latestBuffer
            if startNow {
                busy = true
                lastRun = Date()
            }
            lock.unlock()
            if startNow, let pixels { analyze(pixels) }
            queue.asyncAfter(deadline: .now() + timeout) { [weak self] in self?.expire(ticket) }
        }
    }

    private func expire(_ ticket: Int) {
        lock.lock()
        let waiter = waiters.removeValue(forKey: ticket)
        lock.unlock()
        waiter?.resume(returning: nil)
    }

    /// The newest frame saved as a JPEG in Kyora's inbox.
    private func newestBuffer() -> CVPixelBuffer? {
        lock.lock(); defer { lock.unlock() }
        return latestBuffer
    }

    func jpegOfLatest() async -> URL? {
        guard let pixels = newestBuffer() else { return nil }
        let holder = PixelHolder(pixels)
        return await withCheckedContinuation { (c: CheckedContinuation<URL?, Never>) in
            queue.async {
                let image = CIImage(cvPixelBuffer: holder.buffer)
                let context = CIContext()
                guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                      let data = context.jpegRepresentation(of: image, colorSpace: space, options: [:]) else {
                    c.resume(returning: nil)
                    return
                }
                let stamp = Int(Date().timeIntervalSince1970)
                let url = Inbox.newFolder().appendingPathComponent("camera-\(stamp).jpg")
                do {
                    try data.write(to: url)
                    c.resume(returning: url)
                } catch {
                    c.resume(returning: nil)
                }
            }
        }
    }
}

/// Carries a pixel buffer across threads.
private final class PixelHolder: @unchecked Sendable {
    let buffer: CVPixelBuffer
    init(_ buffer: CVPixelBuffer) { self.buffer = buffer }
}

/// Where files sent to Kyora are kept (Files app › Kyora › Inbox).
enum Inbox {
    static var root: URL { JarvisPaths.ensure(JarvisPaths.root.appendingPathComponent("Inbox", isDirectory: true)) }

    /// A new, empty folder for one arriving file (names never collide).
    static func newFolder() -> URL {
        JarvisPaths.ensure(root.appendingPathComponent(UUID().uuidString.prefix(8).lowercased(), isDirectory: true))
    }
}
