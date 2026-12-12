import KyoraCore
import Observation
import ReplayKit
import Photos
import UIKit
import os

/// Screen sharing during a conversation.
///
/// - Kyora's own screen, live: ReplayKit in-app capture (or, if that is refused, a snapshot of
///   Kyora's window every 2 s) — the browser page, the studio preview, the 3D space…
/// - Other apps: iOS lets only a separate broadcast extension watch other apps live, which a
///   Swift Playground app cannot contain. So while sharing, every new screenshot (side button +
///   volume up, AssistiveTouch, or back tap) is picked up from Photos at once and understood, and
///   Kyora keeps talking in the background (Split View or Slide Over keep it on screen).
@MainActor
final class ScreenShareService: NSObject, PHPhotoLibraryChangeObserver {
    var isSharing: Bool {
        get { access(keyPath: \.isSharing); return _isSharing }
        set { withMutation(keyPath: \.isSharing) { _isSharing = newValue } }
    }
    private var _isSharing: Bool = false
    /// Kyora's own screen is captured live (ReplayKit) or by window snapshots.
    var liveCapture: Bool {
        get { access(keyPath: \.liveCapture); return _liveCapture }
        set { withMutation(keyPath: \.liveCapture) { _liveCapture = newValue } }
    }
    private var _liveCapture: Bool = false
    var snapshotFallback: Bool {
        get { access(keyPath: \.snapshotFallback); return _snapshotFallback }
        set { withMutation(keyPath: \.snapshotFallback) { _snapshotFallback = newValue } }
    }
    private var _snapshotFallback: Bool = false
    /// New screenshots of other apps are watched.
    var watchingScreenshots: Bool {
        get { access(keyPath: \.watchingScreenshots); return _watchingScreenshots }
        set { withMutation(keyPath: \.watchingScreenshots) { _watchingScreenshots = newValue } }
    }
    private var _watchingScreenshots: Bool = false
    /// Photos access is "limited": new screenshots stay hidden from Kyora until full access is given.
    var limitedPhotos: Bool {
        get { access(keyPath: \.limitedPhotos); return _limitedPhotos }
        set { withMutation(keyPath: \.limitedPhotos) { _limitedPhotos = newValue } }
    }
    private var _limitedPhotos: Bool = false
    var latest: SceneSummary? {
        get { access(keyPath: \.latest); return _latest }
        set { withMutation(keyPath: \.latest) { _latest = newValue } }
    }
    private var _latest: SceneSummary?
    /// Where `latest` came from: "jarvis" (this app's screen) or "screenshot".
    var latestOrigin: String {
        get { access(keyPath: \.latestOrigin); return _latestOrigin }
        set { withMutation(keyPath: \.latestOrigin) { _latestOrigin = newValue } }
    }
    private var _latestOrigin: String = ""
    var status: String {
        get { access(keyPath: \.status); return _status }
        set { withMutation(keyPath: \.status) { _status = newValue } }
    }
    private var _status: String = ""

    /// A new screenshot was understood (Kyora says what it sees).
    var onScreenshot: ((SceneSummary) -> Void)?
    private let analyzer = ScreenAnalyzer()
    private var since = Date()
    private var snapshotTimer: Timer?
    private var lastScreenshotID: String?
    private var observing = false

    /// Start sharing; returns what Kyora should say about it.
    /// `replayKit: false` skips the system capture prompt (window snapshots instead).
    func start(korean: Bool, replayKit: Bool = true) async -> String {
        if !isSharing {
            since = Date()
            analyzer.onScene = { @Sendable [weak self] summary in
                Task { @MainActor in self?.receiveLive(summary) }
            }
            if replayKit, await startReplayKit() {
                liveCapture = true
                snapshotFallback = false
            } else {
                startSnapshots()
            }
            isSharing = true
            let before = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            if before == .notDetermined {
                // Asked in the background: the conversation goes on while the Photos prompt is up.
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let access = await self.startScreenshotWatch()
                    self.applyPhotoAccess(access)
                }
            } else {
                applyPhotoAccess(await startScreenshotWatch())
            }
            Log.agent.info("Screen share: live=\(self.liveCapture, privacy: .public) snapshots=\(self.snapshotFallback, privacy: .public) screenshots=\(self.watchingScreenshots, privacy: .public)")
        }
        let asking: Bool = PHPhotoLibrary.authorizationStatus(for: .readWrite) == .notDetermined
        if korean {
            var text = "화면 공유를 시작했습니다. 쿄라 화면은 실시간으로 봅니다."
            if watchingScreenshots {
                text += " 다른 앱은 스크린샷을 찍으시면 바로 보고 말씀드리겠습니다."
            } else if asking {
                text += " 다른 앱을 보여 주시려면 사진 접근을 허용하신 뒤 스크린샷을 찍어 주십시오."
            } else if limitedPhotos {
                text += " 사진 접근이 '제한됨'이라 새 스크린샷이 보이지 않습니다. 다른 앱을 보여 주시려면 설정 › 개인정보 보호 및 보안 › 사진에서 전체 접근을 허용해 주십시오."
            } else {
                text += " 다른 앱을 보여 주시려면 설정 › 개인정보 보호 및 보안 › 사진에서 접근을 허용해 주십시오."
            }
            return text
        }
        var text = "Screen sharing is on, sir. I can see Kyora's screen live."
        if watchingScreenshots {
            text += " For other apps, take a screenshot and I'll look at it straight away."
        } else if asking {
            text += " To show me other apps, allow photo access when iOS asks, then take a screenshot."
        } else if limitedPhotos {
            text += " Photo access is limited, so new screenshots stay hidden from me. To show me other apps, allow full access in Settings › Privacy & Security › Photos."
        } else {
            text += " To show me other apps, allow photo access in Settings › Privacy & Security › Photos so I can see your screenshots."
        }
        return text
    }

    /// The answer to the Photos prompt (or the setting already chosen).
    private func applyPhotoAccess(_ access: PHAuthorizationStatus) {
        guard isSharing else {
            // Sharing ended while the prompt was up.
            if observing { PHPhotoLibrary.shared().unregisterChangeObserver(self); observing = false }
            return
        }
        watchingScreenshots = access == .authorized
        limitedPhotos = access == .limited
        Log.agent.info("Screen share: Photos access \(access.rawValue, privacy: .public), watching screenshots=\(self.watchingScreenshots, privacy: .public)")
    }

    func stop() {
        guard isSharing else { return }
        if liveCapture {
            RPScreenRecorder.shared().stopCapture { _ in }
        }
        snapshotTimer?.invalidate()
        snapshotTimer = nil
        if observing {
            PHPhotoLibrary.shared().unregisterChangeObserver(self)
            observing = false
        }
        isSharing = false
        liveCapture = false
        snapshotFallback = false
        watchingScreenshots = false
        limitedPhotos = false
        Log.agent.info("Screen share: stopped")
    }

    /// A fresh, full look at what is shared: the newest screenshot if it is recent, else Kyora's screen.
    func describeNow() async -> SceneSummary? {
        if latestOrigin == "screenshot", let latest, Date().timeIntervalSince(latest.date) < 120 { return latest }
        guard let image = Self.windowSnapshot() else { return latest }
        let summary = await analyzer.analyze(image: image, source: "screen")
        latest = summary
        latestOrigin = "jarvis"
        return summary
    }

    // MARK: Kyora's own screen

    /// A video frame of the screen goes to the analyser; audio and errors are skipped.
    private nonisolated static func offerFrame(_ buffer: CMSampleBuffer, type: RPSampleBufferType, error: Error?, to analyzer: ScreenAnalyzer) {
        if error != nil { return }
        guard case .video = type else { return }
        analyzer.offer(buffer)
    }

    private func startReplayKit() async -> Bool {
        let recorder = RPScreenRecorder.shared()
        guard recorder.isAvailable else { return false }
        recorder.isMicrophoneEnabled = false
        let analyzer = self.analyzer
        return await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            recorder.startCapture(handler: { @Sendable (buffer: CMSampleBuffer, type: RPSampleBufferType, error: Error?) in
                ScreenShareService.offerFrame(buffer, type: type, error: error, to: analyzer)
            }, completionHandler: { @Sendable (error: Error?) in
                if let error {
                    Log.agent.error("Screen share: ReplayKit refused (\(error.localizedDescription, privacy: .public))")
                }
                c.resume(returning: error == nil)
            })
        }
    }

    private func startSnapshots() {
        snapshotFallback = true
        liveCapture = false
        snapshotTimer?.invalidate()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.takeSnapshot() }
        }
        RunLoop.main.add(timer, forMode: .common)
        snapshotTimer = timer
        takeSnapshot()
    }

    private func takeSnapshot() {
        guard isSharing || snapshotFallback, let image = Self.windowSnapshot() else { return }
        analyzer.offer(image: image)
    }

    /// Kyora's window as a picture (drawn at 1x to keep it cheap).
    static func windowSnapshot() -> CGImage? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
        guard let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: format)
        let image = renderer.image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: false) }
        return image.cgImage
    }

    private func receiveLive(_ summary: SceneSummary) {
        // A screenshot just shared stays the main subject for a while.
        if latestOrigin == "screenshot", let latest, Date().timeIntervalSince(latest.date) < 60 { return }
        latest = summary
        latestOrigin = "jarvis"
    }

    // MARK: Other apps, through screenshots

    /// Ask for Photos access and watch the library. With limited access new screenshots are not
    /// visible to apps, so only full access counts as watching.
    private func startScreenshotWatch() async -> PHAuthorizationStatus {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else { return status }
        if !observing {
            PHPhotoLibrary.shared().register(self)
            observing = true
        }
        return status
    }

    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor in await self.checkForScreenshot() }
    }

    private func checkForScreenshot() async {
        guard isSharing, watchingScreenshots || limitedPhotos else { return }
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "(mediaSubtypes & %d) != 0 AND creationDate > %@",
                                        Int(PHAssetMediaSubtype.photoScreenshot.rawValue), since as NSDate)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = 1
        guard let asset = PHAsset.fetchAssets(with: .image, options: options).firstObject, asset.localIdentifier != lastScreenshotID else { return }
        lastScreenshotID = asset.localIdentifier
        guard let image = await Self.image(for: asset), let cg = image.cgImage else { return }
        let summary = await analyzer.analyze(image: cg, source: "screen")
        latest = summary
        latestOrigin = "screenshot"
        Log.agent.info("Screen share: new screenshot understood")
        onScreenshot?(summary)
    }

    private static func image(for asset: PHAsset) async -> UIImage? {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        options.isSynchronous = false
        let target = CGSize(width: 1800, height: 1800)
        return await withCheckedContinuation { (c: CheckedContinuation<UIImage?, Never>) in
            let once = OnceFlag()
            PHImageManager.default().requestImage(for: asset, targetSize: target, contentMode: .aspectFit, options: options) { @Sendable image, info in
                let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                if degraded { return }
                if once.claim() { c.resume(returning: image) }
            }
        }
    }

    // MARK: Observation (written out instead of the @Observable macro, which made the
    // compiler expand every property: too slow for Swift Playground on the iPad)
    private let _observationRegistrar = ObservationRegistrar()
    nonisolated func access<Member>(keyPath: KeyPath<ScreenShareService, Member>) {
        _observationRegistrar.access(self, keyPath: keyPath)
    }
    nonisolated func withMutation<Member, MutationResult>(keyPath: KeyPath<ScreenShareService, Member>, _ mutation: () throws -> MutationResult) rethrows -> MutationResult {
        try _observationRegistrar.withMutation(of: self, keyPath: keyPath, mutation)
    }
}

extension ScreenShareService: Observation.Observable {}

/// Lets a callback resume a continuation only once.
final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var used = false
    func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if used { return false }
        used = true
        return true
    }
}

/// Analyses shared-screen frames off the main thread, at most one every 2 s.
final class ScreenAnalyzer: @unchecked Sendable {
    var onScene: (@Sendable (SceneSummary) -> Void)?
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "jarvis.screen-vision", qos: .utility)
    private var busy = false
    private var lastRun = Date.distantPast

    private func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !busy, Date().timeIntervalSince(lastRun) >= 2 else { return false }
        busy = true
        lastRun = Date()
        return true
    }

    private func done() {
        lock.lock(); busy = false; lock.unlock()
    }

    func offer(_ sampleBuffer: CMSampleBuffer) {
        guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer), claim() else { return }
        let holder = BufferBox(pixels)
        queue.async {
            let summary = VisionEngine.analyze(pixelBuffer: holder.buffer, source: "screen")
            self.done()
            self.onScene?(summary)
        }
    }

    func offer(image: CGImage) {
        guard claim() else { return }
        let box = ImageBox(image)
        queue.async {
            let summary = VisionEngine.analyze(cgImage: box.image, source: "screen")
            self.done()
            self.onScene?(summary)
        }
    }

    func analyze(image: CGImage, source: String) async -> SceneSummary {
        let box = ImageBox(image)
        return await withCheckedContinuation { (c: CheckedContinuation<SceneSummary, Never>) in
            queue.async { c.resume(returning: VisionEngine.analyze(cgImage: box.image, source: source)) }
        }
    }
}

private final class BufferBox: @unchecked Sendable {
    let buffer: CVPixelBuffer
    init(_ buffer: CVPixelBuffer) { self.buffer = buffer }
}

final class ImageBox: @unchecked Sendable {
    let image: CGImage
    init(_ image: CGImage) { self.image = image }
}
