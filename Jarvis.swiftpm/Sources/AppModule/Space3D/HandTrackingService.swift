import KyoraCore
@preconcurrency import AVFoundation
import Vision
import UIKit
import Observation

/// Camera hand tracking (front camera + Vision hand-pose) that drives the 3D
/// space like a holographic workshop: pinch with thumb and index to grab and
/// drag, pinch with both hands and spread/close them to scale, twist to rotate.
/// Can be switched off by button or voice ("hand tracking off" / "손 인식 꺼").
@MainActor
final class HandTrackingService: NSObject {
    var isRunning: Bool {
        get { access(keyPath: \.isRunning); return _isRunning }
        set { withMutation(keyPath: \.isRunning) { _isRunning = newValue } }
    }
    private var _isRunning: Bool = false
    var status: String {
        get { access(keyPath: \.status); return _status }
        set { withMutation(keyPath: \.status) { _status = newValue } }
    }
    private var _status: String = ""
    /// Normalised (0…1, mirrored) fingertip points for the on-screen hand overlay.
    var overlayPoints: [CGPoint] {
        get { access(keyPath: \.overlayPoints); return _overlayPoints }
        set { withMutation(keyPath: \.overlayPoints) { _overlayPoints = newValue } }
    }
    private var _overlayPoints: [CGPoint] = []
    var pinching: Bool {
        get { access(keyPath: \.pinching); return _pinching }
        set { withMutation(keyPath: \.pinching) { _pinching = newValue } }
    }
    private var _pinching: Bool = false

    var onEvents: (([HandGestureEvent]) -> Void)?
    private let processor = HandPoseProcessor()

    /// Uses the shared camera (front), so it can run together with live vision.
    func start() async {
        guard !isRunning else { return }
        processor.onResult = { @Sendable [weak self] (hands: [HandLandmarks], time: Double) in
            Task { @MainActor in self?.handle(hands, time: time) }
        }
        let processor = self.processor
        let ok = await CameraHub.shared.subscribe("hands", position: .front) { @Sendable buffer in processor.process(buffer) }
        guard ok else {
            let denied: Bool = AVCaptureDevice.authorizationStatus(for: .video) == .denied
            status = denied ? "Camera permission denied" : "No camera available"
            return
        }
        isRunning = true
        status = ""
    }

    func stop() {
        guard isRunning else { return }
        CameraHub.shared.unsubscribe("hands")
        isRunning = false
        overlayPoints = []
        onEvents?([.handsLost])
    }

    private var interpreter: HandGestureInterpreter {
        get { access(keyPath: \.interpreter); return _interpreter }
        set { withMutation(keyPath: \.interpreter) { _interpreter = newValue } }
    }
    private var _interpreter: HandGestureInterpreter = HandGestureInterpreter(mirrored: true)

    private func handle(_ hands: [HandLandmarks], time: Double) {
        var points: [CGPoint] = []
        for h in hands {
            for p in [h.thumbTip, h.indexTip, h.wrist, h.middleMCP] {
                points.append(CGPoint(x: 1 - p.x, y: p.y))
            }
        }
        overlayPoints = points
        let events = interpreter.process(hands, time: time)
        pinching = events.contains { e in
            switch e {
            case .grabBegan, .grabMoved, .twoHandBegan, .twoHandScale, .twoHandRotate: return true
            default: return false
            }
        }
        if !events.isEmpty { onEvents?(events) }
    }

    // MARK: Observation (written out instead of the @Observable macro, which made the
    // compiler expand every property: too slow for Swift Playground on the iPad)
    private let _observationRegistrar = ObservationRegistrar()
    nonisolated func access<Member>(keyPath: KeyPath<HandTrackingService, Member>) {
        _observationRegistrar.access(self, keyPath: keyPath)
    }
    nonisolated func withMutation<Member, MutationResult>(keyPath: KeyPath<HandTrackingService, Member>, _ mutation: () throws -> MutationResult) rethrows -> MutationResult {
        try _observationRegistrar.withMutation(of: self, keyPath: keyPath, mutation)
    }
}

extension HandTrackingService: Observation.Observable {}

/// Runs Vision on camera frames off the main thread (frames come from `CameraHub`, already
/// rotated upright).
final class HandPoseProcessor: @unchecked Sendable {
    var onResult: (@Sendable ([HandLandmarks], Double) -> Void)?
    private let request: VNDetectHumanHandPoseRequest = {
        let r = VNDetectHumanHandPoseRequest()
        r.maximumHandCount = 2
        return r
    }()

    func process(_ sampleBuffer: CMSampleBuffer) {
        let handler = VNImageRequestHandler(cmSampleBuffer: sampleBuffer, orientation: .up, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return
        }
        let time = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        var hands: [HandLandmarks] = []
        for observation in request.results ?? [] {
            guard let thumb = try? observation.recognizedPoint(.thumbTip),
                  let index = try? observation.recognizedPoint(.indexTip),
                  let wrist = try? observation.recognizedPoint(.wrist),
                  let middle = try? observation.recognizedPoint(.middleMCP) else { continue }
            let minConfidence = min(thumb.confidence, index.confidence, wrist.confidence, middle.confidence)
            guard minConfidence > 0.3 else { continue }
            // Vision uses a bottom-left origin; convert to top-left.
            func p(_ v: VNRecognizedPoint) -> Point2 { Point2(x: Double(v.location.x), y: 1 - Double(v.location.y)) }
            let chirality: String?
            switch observation.chirality {
            case .left: chirality = "left"
            case .right: chirality = "right"
            default: chirality = nil
            }
            hands.append(HandLandmarks(thumbTip: p(thumb), indexTip: p(index), wrist: p(wrist), middleMCP: p(middle),
                                       confidence: Double(minConfidence), chirality: chirality))
        }
        onResult?(hands, time.isFinite ? time : CACurrentMediaTime())
    }
}
