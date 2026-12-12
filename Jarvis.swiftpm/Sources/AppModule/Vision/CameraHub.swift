import KyoraCore
@preconcurrency import AVFoundation
import UIKit

/// The one camera session in Kyora, shared by hand tracking and live vision: iOS runs a single
/// camera session per app at a time, so both receive the same frames from here. All session
/// work happens on the camera queue, never on the main thread.
final class CameraHub: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    static let shared = CameraHub()

    let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    let queue = DispatchQueue(label: "jarvis.camera", qos: .userInitiated)

    private let lock = NSLock()
    private var subscribers: [String: @Sendable (CMSampleBuffer) -> Void] = [:]
    private var input: AVCaptureDeviceInput?
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var currentPosition: AVCaptureDevice.Position = .front
    private var outputAdded = false
    private var frame = 0

    /// Which camera is in use (thread-safe).
    var position: AVCaptureDevice.Position {
        lock.lock(); defer { lock.unlock() }
        return currentPosition
    }

    /// The camera in use (for the preview's rotation).
    var device: AVCaptureDevice? {
        lock.lock(); defer { lock.unlock() }
        return currentDevice
    }
    private var currentDevice: AVCaptureDevice?

    var isRunning: Bool { session.isRunning }

    /// Camera permission (asks once).
    static func authorize() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video)
        default: return false
        }
    }

    /// Deliver frames to `id` (starting the camera if needed). `position` nil keeps the current camera.
    func subscribe(_ id: String, position wanted: AVCaptureDevice.Position? = nil,
                   _ handler: @escaping @Sendable (CMSampleBuffer) -> Void) async -> Bool {
        guard await Self.authorize() else { return false }
        return await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            queue.async {
                self.lock.lock()
                self.subscribers[id] = handler
                self.lock.unlock()
                let ok = self.configure(wanted)
                if ok && !self.session.isRunning { self.session.startRunning() }
                c.resume(returning: ok && self.session.isRunning)
            }
        }
    }

    func unsubscribe(_ id: String) {
        queue.async {
            self.lock.lock()
            self.subscribers[id] = nil
            let empty = self.subscribers.isEmpty
            self.lock.unlock()
            if empty && self.session.isRunning { self.session.stopRunning() }
        }
    }

    /// Switch between the front and back camera.
    func use(_ position: AVCaptureDevice.Position) async -> Bool {
        await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            queue.async { c.resume(returning: self.configure(position)) }
        }
    }

    /// Camera queue only.
    private func configure(_ wanted: AVCaptureDevice.Position?) -> Bool {
        let target = wanted ?? position
        if let current = input, current.device.position == target { return true }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
        let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: target) ?? AVCaptureDevice.default(for: .video)
        guard let device, let newInput = try? AVCaptureDeviceInput(device: device) else { return input != nil }
        if let old = input { session.removeInput(old) }
        guard session.canAddInput(newInput) else {
            if let old = input, session.canAddInput(old) { session.addInput(old) }
            return input != nil
        }
        session.addInput(newInput)
        input = newInput
        if !outputAdded {
            output.alwaysDiscardsLateVideoFrames = true
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            output.setSampleBufferDelegate(self, queue: queue)
            if session.canAddOutput(output) {
                session.addOutput(output)
                outputAdded = true
            }
        }
        if let connection = output.connection(with: .video) {
            let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
            rotation = coordinator
            let angle = coordinator.videoRotationAngleForHorizonLevelCapture
            if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
        }
        lock.lock()
        currentPosition = device.position
        currentDevice = device
        lock.unlock()
        return true
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        frame += 1
        if frame % 60 == 0, let c = rotation {
            let angle = c.videoRotationAngleForHorizonLevelCapture
            if connection.isVideoRotationAngleSupported(angle), connection.videoRotationAngle != angle { connection.videoRotationAngle = angle }
        }
        lock.lock()
        let handlers = Array(subscribers.values)
        lock.unlock()
        for handler in handlers { handler(sampleBuffer) }
    }
}
