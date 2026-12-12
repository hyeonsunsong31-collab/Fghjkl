import KyoraCore
import Vision
import CoreImage
import CoreVideo
import UIKit
import os

/// On-device scene understanding for camera frames, shared screens and pictures (Apple Vision,
/// no network): what is in view, any text (Korean and English), QR codes and barcodes, people,
/// faces, animals, hands and raised fingers, and the main colours. Call off the main thread.
enum VisionEngine {
    /// Analyse a camera or screen frame.
    static func analyze(pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation = .up, source: String,
                        readText: Bool = true) -> SceneSummary {
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: orientation, options: [:])
        var summary = run(handler, source: source, readText: readText, fallback: CIImage(cvPixelBuffer: pixelBuffer))
        let (colors, brightness) = palette(pixelBuffer: pixelBuffer)
        summary.colors = colors
        summary.brightness = brightness
        return summary
    }

    /// Analyse a picture (attachment, screenshot, snapshot).
    static func analyze(cgImage original: CGImage, orientation: CGImagePropertyOrientation = .up, source: String, readText: Bool = true) -> SceneSummary {
        // A full iPad screen or a 12-megapixel photo is read as well at 2048 px, in a fraction of the time.
        let cgImage = fitted(original, maxSide: 2048)
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
        var summary = run(handler, source: source, readText: readText, fallback: CIImage(cgImage: cgImage))
        let (colors, brightness) = palette(cgImage: cgImage)
        summary.colors = colors
        summary.brightness = brightness
        return summary
    }

    static func analyze(image: UIImage, source: String) -> SceneSummary? {
        var cg: CGImage? = image.cgImage
        if cg == nil, let ci = image.ciImage ?? CIImage(image: image) { cg = CIContext().createCGImage(ci, from: ci.extent) }
        guard let cgImage = cg else { return nil }
        return analyze(cgImage: cgImage, orientation: CGImagePropertyOrientation(image.imageOrientation), source: source)
    }

    /// The image scaled down so its longest side is at most `maxSide` pixels.
    static func fitted(_ image: CGImage, maxSide: Int) -> CGImage {
        let longest = max(image.width, image.height)
        guard longest > maxSide else { return image }
        let scale = Double(maxSide) / Double(longest)
        let width = max(1, Int(Double(image.width) * scale)), height = max(1, Int(Double(image.height) * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage() ?? image
    }

    /// QR codes with Core Image's classic detector: works where Vision's barcode model finds
    /// nothing (simulators, some older devices) and costs little.
    private static func qrCodes(in image: CIImage) -> [String] {
        let options: [String: Any] = [CIDetectorAccuracy: CIDetectorAccuracyHigh]
        guard let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: options) else { return [] }
        var found: [String] = []
        for feature in detector.features(in: image) {
            if let qr = feature as? CIQRCodeFeature, let message = qr.messageString, !found.contains(message) { found.append(message) }
        }
        return found
    }

    private static func run(_ handler: VNImageRequestHandler, source: String, readText: Bool, fallback: CIImage?) -> SceneSummary {
        let classify = VNClassifyImageRequest()
        let barcodes = VNDetectBarcodesRequest()
        let faces = VNDetectFaceRectanglesRequest()
        let humans = VNDetectHumanRectanglesRequest()
        humans.upperBodyOnly = false
        let animals = VNRecognizeAnimalsRequest()
        let hands = VNDetectHumanHandPoseRequest()
        hands.maximumHandCount = 2
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .accurate
        text.usesLanguageCorrection = true
        text.recognitionLanguages = ["ko-KR", "en-US"]
        var requests: [VNRequest] = [classify, barcodes, faces, humans, animals, hands]
        if readText { requests.insert(text, at: 0) }
        // One by one: a request this device cannot run (some need the Neural Engine) must not
        // stop the others. The handler keeps the decoded image between calls.
        for request in requests {
            do {
                try handler.perform([request])
            } catch {
                reportOnce(String(describing: type(of: request)), error)
            }
        }
        var s = SceneSummary()
        s.source = source
        s.date = Date()
        let labels: [VNClassificationObservation] = classify.results ?? []
        s.labels = labels.filter { $0.confidence >= 0.1 }.prefix(12).map { SceneLabel(name: $0.identifier, confidence: Double($0.confidence)) }
        let codes: [VNBarcodeObservation] = barcodes.results ?? []
        var payloads: [String] = []
        for c in codes { if let p = c.payloadStringValue, !payloads.contains(p) { payloads.append(p) } }
        if payloads.isEmpty, let fallback { payloads = qrCodes(in: fallback) }
        s.barcodes = payloads
        s.faces = faces.results?.count ?? 0
        s.people = (humans.results ?? []).filter { $0.confidence >= 0.5 }.count
        let animalObservations: [VNRecognizedObjectObservation] = animals.results ?? []
        s.animals = animalObservations.compactMap { $0.labels.first?.identifier.lowercased() }
        let handObservations: [VNHumanHandPoseObservation] = hands.results ?? []
        s.hands = handObservations.count
        if !handObservations.isEmpty {
            s.fingers = handObservations.compactMap { fingerCount($0) }.reduce(0, +)
        }
        if readText {
            let lines: [VNRecognizedTextObservation] = text.results ?? []
            // Reading order: top to bottom, then left to right (Vision's origin is bottom-left).
            let sorted = lines.sorted { a, b in
                let dy = a.boundingBox.midY - b.boundingBox.midY
                if abs(dy) > 0.02 { return dy > 0 }
                return a.boundingBox.minX < b.boundingBox.minX
            }
            s.textLines = sorted.compactMap { obs -> String? in
                guard let best = obs.topCandidates(1).first, best.confidence >= 0.3 else { return nil }
                return best.string
            }
        }
        return s
    }

    private static let reported = ReportedFailures()

    private static func reportOnce(_ name: String, _ error: Error) {
        guard reported.first(name) else { return }
        Log.agent.error("Vision: \(name, privacy: .public) unavailable here (\(error.localizedDescription, privacy: .public))")
    }

    /// Raised fingers of one hand.
    private static func fingerCount(_ obs: VNHumanHandPoseObservation) -> Int? {
        func point(_ name: VNHumanHandPoseObservation.JointName) -> Point2? {
            guard let p = try? obs.recognizedPoint(name), p.confidence > 0.3 else { return nil }
            return Point2(x: Double(p.location.x), y: Double(1 - p.location.y))
        }
        guard let wrist = point(.wrist), let thumbTip = point(.thumbTip), let thumbIP = point(.thumbIP), let thumbMP = point(.thumbMP) else {
            return nil
        }
        let joints: [(VNHumanHandPoseObservation.JointName, VNHumanHandPoseObservation.JointName, VNHumanHandPoseObservation.JointName)] = [
            (.indexTip, .indexPIP, .indexMCP), (.middleTip, .middlePIP, .middleMCP),
            (.ringTip, .ringPIP, .ringMCP), (.littleTip, .littlePIP, .littleMCP),
        ]
        var fingers: [(tip: Point2, pip: Point2, mcp: Point2)] = []
        for (t, p, m) in joints {
            if let tip = point(t), let pip = point(p), let mcp = point(m) { fingers.append((tip: tip, pip: pip, mcp: mcp)) }
        }
        guard fingers.count >= 3 else { return nil }
        return FingerCounter.count(FingerCounter.Hand(wrist: wrist, thumb: (tip: thumbTip, ip: thumbIP, mp: thumbMP), fingers: fingers))
    }

    // MARK: Colours

    /// Main colour names and brightness from a BGRA camera frame (sampled grid).
    static func palette(pixelBuffer: CVPixelBuffer) -> ([String], Double) {
        guard CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA else { return ([], 0.5) }
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return ([], 0.5) }
        let width = CVPixelBufferGetWidth(pixelBuffer), height = CVPixelBufferGetHeight(pixelBuffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let pixels = base.assumingMemoryBound(to: UInt8.self)
        var samples: [(Double, Double, Double)] = []
        let steps = 24
        for gy in 0..<steps {
            for gx in 0..<steps {
                let x = (gx * width) / steps + width / (steps * 2)
                let y = (gy * height) / steps + height / (steps * 2)
                let offset = y * rowBytes + x * 4
                let b = Double(pixels[offset]) / 255, g = Double(pixels[offset + 1]) / 255, r = Double(pixels[offset + 2]) / 255
                samples.append((r, g, b))
            }
        }
        return summarize(samples)
    }

    /// Main colour names and brightness of a picture (drawn into a tiny bitmap).
    static func palette(cgImage: CGImage) -> ([String], Double) {
        let size = 24
        var data = [UInt8](repeating: 0, count: size * size * 4)
        let drawn: Bool = data.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .low
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: size, height: size))
            return true
        }
        guard drawn else { return ([], 0.5) }
        var samples: [(Double, Double, Double)] = []
        for i in stride(from: 0, to: data.count, by: 4) {
            samples.append((Double(data[i]) / 255, Double(data[i + 1]) / 255, Double(data[i + 2]) / 255))
        }
        return summarize(samples)
    }

    private static func summarize(_ samples: [(Double, Double, Double)]) -> ([String], Double) {
        guard !samples.isEmpty else { return ([], 0.5) }
        var counts: [String: Int] = [:]
        var light: Double = 0
        for (r, g, b) in samples {
            let name: String = SceneSummary.colorName(r: r, g: g, b: b)
            counts[name, default: 0] += 1
            let lum: Double = 0.2126 * r + 0.7152 * g + 0.0722 * b
            light += lum
        }
        let total: Double = Double(samples.count)
        // The (up to) three colours covering at least 12% each, most common first. A loop, not a
        // chain of closures: Swift Playground type-checks each expression under a small memory limit.
        let ranked: [(key: String, value: Int)] = counts.sorted(by: Self.moreCommon)
        var names: [String] = []
        for entry in ranked where names.count < 3 {
            let share: Double = Double(entry.value) / total
            if share >= 0.12 { names.append(entry.key) }
        }
        return (names, light / total)
    }

    private static func moreCommon(_ a: (key: String, value: Int), _ b: (key: String, value: Int)) -> Bool {
        a.value > b.value
    }
}

extension CGImagePropertyOrientation {
    init(_ ui: UIImage.Orientation) {
        switch ui {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}


/// Remembers which Vision requests already reported a failure (log each once).
private final class ReportedFailures: @unchecked Sendable {
    private let lock = NSLock()
    private var names: Set<String> = []
    func first(_ name: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return names.insert(name).inserted
    }
}
