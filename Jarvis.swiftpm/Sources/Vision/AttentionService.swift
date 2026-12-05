@preconcurrency import AVFoundation
import Vision
import os

/// Optional "look at me" cue for telling whether the user talks to Jarvis: while Jarvis is awake
/// and the option is on, the front camera checks a few times a second whether a face looks at the
/// screen. Nothing is recorded or kept except "looking / looking away / nobody" for the last
/// seconds; frames are dropped at once.
final class AttentionService: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [(time: Double, state: AddresseeDetector.Attention)] = []
    private var frame = 0
    private var busy = false
    private(set) var running = false
    private static let subscriberID = "attention"

    /// Start watching (asks for camera permission the first time). False when there is no
    /// camera or permission.
    @MainActor
    func start() async -> Bool {
        guard !running else { return true }
        // Use whatever camera another feature already has on; otherwise the front camera.
        let position: AVCaptureDevice.Position? = CameraHub.shared.isRunning ? nil : .front
        let ok = await CameraHub.shared.subscribe(Self.subscriberID, position: position) { @Sendable [weak self] buffer in
            self?.process(buffer)
        }
        running = ok
        let state: String = ok ? "on" : "unavailable"
        Log.agent.info("Attention: camera \(state, privacy: .public)")
        return ok
    }

    @MainActor
    func stop() {
        guard running else { return }
        running = false
        CameraHub.shared.unsubscribe(Self.subscriberID)
        lock.lock(); samples.removeAll(); lock.unlock()
    }

    /// Where the user looked between `start` and `end` (unknown without samples).
    func attention(from start: Date, to end: Date) -> AddresseeDetector.Attention {
        let from: Double = start.timeIntervalSinceReferenceDate - 0.5
        let to: Double = end.timeIntervalSinceReferenceDate + 0.3
        lock.lock()
        let window = samples.filter { $0.time >= from && $0.time <= to }
        lock.unlock()
        guard !window.isEmpty else { return .unknown }
        let looking = window.filter { $0.state == .lookingAtScreen }.count
        if Double(looking) >= Double(window.count) * 0.4 { return .lookingAtScreen }
        if window.contains(where: { $0.state == .lookingAway }) { return .lookingAway }
        return .noFace
    }

    /// Camera queue: every sixth frame (about 5 a second), find the largest face and its pose.
    private func process(_ buffer: CMSampleBuffer) {
        frame += 1
        guard frame % 6 == 0, !busy, CameraHub.shared.position == .front,
              let pixels = CMSampleBufferGetImageBuffer(buffer) else { return }
        busy = true
        defer { busy = false }
        let request = VNDetectFaceRectanglesRequest()
        request.revision = VNDetectFaceRectanglesRequestRevision3
        let handler = VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up, options: [:])
        try? handler.perform([request])
        let faces: [VNFaceObservation] = request.results ?? []
        var state: AddresseeDetector.Attention = .noFace
        if let face = faces.max(by: { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height }) {
            let yaw: Double = abs(face.yaw?.doubleValue ?? 0)
            let pitch: Double = abs(face.pitch?.doubleValue ?? 0)
            // Facing the screen and close enough to be using the iPad.
            let facing: Bool = yaw <= 0.5 && pitch <= 0.45
            let near: Bool = face.boundingBox.width >= 0.1
            state = facing && near ? .lookingAtScreen : .lookingAway
        }
        let now: Double = Date().timeIntervalSinceReferenceDate
        lock.lock()
        samples.append((now, state))
        samples.removeAll { now - $0.time > 15 }
        lock.unlock()
    }
}
