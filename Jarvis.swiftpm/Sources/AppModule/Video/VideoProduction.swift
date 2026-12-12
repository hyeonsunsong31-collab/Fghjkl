import KyoraCore
import Foundation
import UIKit
import CoreVideo
import Metal
import os

/// A finished video and how it was made.
struct VideoResult: Codable, Identifiable, Equatable {
    var id: UUID
    var fileName: String
    var subtitleName: String?
    var title: String
    var style: VideoBrief.Style
    var seconds: Double
    var width: Int
    var height: Int
    var fps: Int
    var created: Date
    var request: String
    /// "GPU 3D", "CPU 3D", "vector 2D", "pixel art", "photographs", "illustrations".
    var renderer: String
    var report: String
    var passed: Bool
    var score: Int
    var credits: [String]
    var renderSeconds: Double
    /// What was asked for, so changes still work after the app restarts.
    var brief: VideoBrief?

    var url: URL { JarvisPaths.videos.appendingPathComponent(fileName) }
    var subtitlesURL: URL? { subtitleName.map { JarvisPaths.videos.appendingPathComponent($0) } }
    var thumbnailURL: URL { JarvisPaths.videos.appendingPathComponent((fileName as NSString).deletingPathExtension + ".jpg") }
    var noteURL: URL { JarvisPaths.videos.appendingPathComponent((fileName as NSString).deletingPathExtension + ".json") }
}

/// Makes one video from a plan, entirely on the device: pictures (animation in any of the
/// five styles, or free photographs, or on-device illustrations), the soundtrack with
/// narration, every frame composed with its text, H.264/AAC encoding, and a quality check
/// that can send the frames round again with a fix.
final class VideoProduction {
    enum Stage: String {
        case pictures, sound, frames, finishing, checking
    }

    /// Stage, fraction of the stage done, and now and then a preview of the latest frame.
    typealias Progress = @Sendable (Stage, Double, CGImage?) -> Void

    private(set) var plan: VideoPlan
    let brief: VideoBrief
    let korean: Bool
    private var pictures: [Int: ShotPicture] = [:]
    private var renderer: String = ""

    init(plan: VideoPlan, brief: VideoBrief) {
        self.plan = plan
        self.brief = brief
        korean = brief.korean
    }

    static var gpuAvailable: Bool { MTLCreateSystemDefaultDeviceAvailable.value }

    // MARK: Running

    func run(progress: @escaping Progress) async throws -> VideoResult {
        let started = Date()
        // 1. Pictures for photo-based videos (or animation when there are none).
        var photoMode: Bool = false
        if brief.source == .internet || brief.source == .generated {
            progress(.pictures, 0, nil)
            if brief.source == .internet {
                pictures = await VideoMediaFetcher.photographs(for: plan, topic: brief.topic) { f in progress(.pictures, f, nil) }
            } else {
                pictures = await VideoMediaFetcher.illustrations(for: plan) { f in progress(.pictures, f, nil) }
            }
            // At least half the shots need a picture, or the animation is the better video.
            photoMode = pictures.count * 2 >= plan.shots.count && !pictures.isEmpty
            if photoMode {
                let items: [MediaItem] = plan.shots.indices.compactMap { pictures[$0]?.item }
                plan.overlays += VideoAssembly.creditOverlays(items, duration: plan.duration, korean: korean)
            }
        }
        try Task.checkCancellation()

        // 2. The soundtrack: music, effects, ambience, and the narration recorded on the device.
        progress(.sound, 0, nil)
        let lines: [VideoNarrator.Line] = await VideoNarrator.record(plan.narration, korean: korean, sampleRate: VideoSoundtrack.defaultSampleRate)
        try Task.checkCancellation()
        progress(.sound, 0.4, nil)
        let speech: [ClosedRange<Double>]? = lines.isEmpty ? nil : VideoNarrator.ranges(lines)
        var mix: VideoSoundtrack.Result = VideoSoundtrack.render(plan, speech: speech)
        if !lines.isEmpty {
            VideoNarrator.mix(lines, into: &mix.audio)
            VideoSoundtrack.finish(&mix.audio)
            mix.stats = VideoSoundtrack.stats(mix.audio)
        }
        let hasSound: Bool = mix.stats.peak > 0.001
        progress(.sound, 1, nil)
        try Task.checkCancellation()

        // 3. Frames, encoded as they are made; then the quality check, once more with a fix.
        let base: String = VideoAssembly.fileName(title: plan.title, date: started)
        let fileName: String = base + ".mp4"
        let url: URL = JarvisPaths.videos.appendingPathComponent(fileName)
        var attempt: Int = 0
        var exposureBias: Float = 1
        var forceCPU: Bool = false
        var report = VideoQuality.Report(times: [], frames: [], motion: [], audio: nil, issues: [])
        var thumbnail: CGImage? = nil
        while true {
            let outcome = try await renderFrames(to: url, audio: hasSound ? mix.audio : nil, photoMode: photoMode, exposureBias: exposureBias,
                                                 forceCPU: forceCPU, progress: progress)
            thumbnail = outcome.thumbnail
            progress(.checking, 0.5, nil)
            var checkPlan: VideoPlan = plan
            if let first = outcome.samples.first?.image {
                checkPlan.width = first.width
                checkPlan.height = first.height
            }
            report = VideoQuality.check(checkPlan, frames: outcome.samples, audio: hasSound ? mix.stats : nil)
            Log.tools.info("Video: attempt \(attempt + 1, privacy: .public) renderer=\(self.renderer, privacy: .public) \(report.summary(korean: false), privacy: .public)")
            if report.passed || attempt >= 1 { break }
            attempt += 1
            // One more pass with what the check suggests.
            let gain: Double = VideoQuality.exposureGain(report)
            if report.issues.contains(where: { $0.kind == .blank || $0.kind == .frozen }) {
                forceCPU = true
            } else if Swift.abs(gain - 1) > 0.05 {
                exposureBias = Float(gain)
            } else {
                break
            }
        }
        progress(.finishing, 1, nil)

        var subtitleName: String? = nil
        let srt: String = plan.srt()
        if !srt.isEmpty {
            subtitleName = base + ".srt"
            try? srt.write(to: JarvisPaths.videos.appendingPathComponent(base + ".srt"), atomically: true, encoding: .utf8)
        }
        let credits: [String] = plan.shots.indices.compactMap { pictures[$0]?.item?.credit }
        let result = VideoResult(id: UUID(), fileName: fileName, subtitleName: subtitleName, title: plan.title, style: plan.style,
                                 seconds: plan.duration, width: plan.width, height: plan.height, fps: plan.fps, created: started,
                                 request: brief.request, renderer: renderer, report: report.summary(korean: korean), passed: report.passed,
                                 score: report.score, credits: credits, renderSeconds: Date().timeIntervalSince(started), brief: brief)
        if let t = thumbnail, let jpeg = UIImage(cgImage: t).jpegData(compressionQuality: 0.8) {
            try? jpeg.write(to: result.thumbnailURL)
        }
        if let note = try? JSONEncoder().encode(result) { try? note.write(to: result.noteURL) }
        return result
    }

    private struct FramesOutcome {
        var samples: [(time: Double, image: PixelImage)]
        var thumbnail: CGImage?
    }

    // MARK: Frames

    private func renderFrames(to url: URL, audio: AudioBuffer?, photoMode: Bool, exposureBias: Float, forceCPU: Bool,
                              progress: @escaping Progress) async throws -> FramesOutcome {
        let width: Int = plan.width
        let height: Int = plan.height
        let encoder = try VideoEncoder(url: url, width: width, height: height, fps: plan.fps, audio: audio)
        let compositor = VideoCompositor(width: width, height: height)
        let total: Int = plan.frameCount
        let sampleTimes: [Double] = VideoQuality.sampleTimes(plan, maxCount: 12)
        var nextSample: Int = 0
        var samples: [(time: Double, image: PixelImage)] = []
        var thumbnail: CGImage?
        var lastPreview = Date.distantPast

        // The picture source for this video.
        var flat: FlatRenderer?
        var pixel: PixelRenderer?
        var gpu: SceneKitVideoRenderer?
        var soft: SoftVideoRenderer?
        if photoMode {
            renderer = brief.source == .internet ? "photographs" : "illustrations"
        } else {
            switch plan.style {
            case .flat2D:
                flat = FlatRenderer(plan: plan, width: width, height: height)
                renderer = "vector 2D"
            case .pixel2D:
                pixel = PixelRenderer(plan: plan)
                renderer = "pixel art"
            case .hd2D, .toon3D, .realistic:
                if !forceCPU, let g = SceneKitVideoRenderer(plan: plan, style: plan.style, width: width, height: height) {
                    g.exposureBias = exposureBias
                    gpu = g
                    renderer = "GPU 3D"
                } else {
                    let size = VideoAssembly.softRenderSize(width: width, height: height)
                    soft = SoftVideoRenderer(plan: plan, width: size.width, height: size.height, style: plan.style)
                    renderer = "CPU 3D"
                }
            }
        }
        let look: Look3D = Look3D.forStyle(plan.style)

        do {
            var frameSeconds: Double = 0
            var encodeSeconds: Double = 0
            var lastProgress = Date.distantPast
            for index in 0..<total {
                try Task.checkCancellation()
                let frameStarted = Date()
                let t: Double = Double(index) / Double(plan.fps)
                let frame: VideoFrame = VideoFrame.make(plan, at: t)
                guard let buffer = encoder.makePixelBuffer() else { throw VideoEncoderError.write("no frame buffer") }

                if let g = gpu {
                    let scene: CGImage? = g.render(frame)
                    compositor.draw(into: buffer) { ctx in
                        if let cam = g.camera3D, let light = g.light {
                            compositor.drawSky(in: ctx, camera: cam, light: light, look: look, exposure: g.skyExposure,
                                               seed: plan.seed &+ UInt64(frame.shotIndex))
                        }
                        if let s = scene { compositor.drawFill(s, in: ctx, crisp: false) }
                    }
                    let focusY: Double = Self.leadScreenY(frame, camera: g.camera3D, height: height)
                    compositor.finishLook(look, buffer: buffer, focusY: focusY)
                    compositor.draw(into: buffer) { ctx in
                        if let cam = g.camera3D {
                            compositor.drawParticles(VideoParticles.particles(frame, seed: plan.seed), camera: cam, in: ctx)
                        }
                        compositor.drawFade(frame.fade, white: frame.fadeWhite, in: ctx)
                        compositor.drawOverlays(frame.overlays, in: ctx)
                    }
                } else {
                    compositor.draw(into: buffer) { ctx in
                        ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
                        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
                        if photoMode {
                            self.drawPicture(frame, in: ctx, compositor: compositor)
                            compositor.drawFade(frame.fade, white: frame.fadeWhite, in: ctx)
                        } else if let f = flat {
                            // The vector style draws its own fade.
                            compositor.drawFlat(f.render(frame).ops, in: ctx, scale: 1)
                        } else if let p = pixel {
                            if let img = VideoCompositor.cgImage(p.render(frame)) { compositor.drawFill(img, in: ctx, crisp: true) }
                        } else if let s = soft {
                            if let img = VideoCompositor.cgImage(s.render(frame)) { compositor.drawFill(img, in: ctx, crisp: false) }
                        }
                        compositor.drawOverlays(frame.overlays, in: ctx)
                    }
                }

                // Frames for the quality check, the thumbnail and the preview, copied before the
                // encoder owns the buffer.
                let wantSample: Bool = nextSample < sampleTimes.count && t + 0.5 / Double(plan.fps) >= sampleTimes[nextSample]
                let wantPreview: Bool = Date().timeIntervalSince(lastPreview) > 2
                var image: CGImage? = nil
                if wantSample || wantPreview { image = compositor.snapshot(buffer) }
                if wantSample {
                    nextSample += 1
                    if let img = image, let small = VideoCompositor.pixelImage(img, width: 320) { samples.append((t, small)) }
                    if thumbnail == nil && t >= plan.duration * 0.3 { thumbnail = image }
                }
                if wantPreview { lastPreview = Date() }

                let composed = Date()
                try await encoder.append(buffer, index: index)
                encodeSeconds += Date().timeIntervalSince(composed)
                frameSeconds += Date().timeIntervalSince(frameStarted)
                if (index + 1) % 15 == 0 || index + 1 == total {
                    let per: String = String(format: "%.2f", frameSeconds / Double(index + 1))
                    let enc: String = String(format: "%.2f", encodeSeconds / Double(index + 1))
                    let gpuPart: String = gpu.map { String(format: " gpu %.2f s at %ld%%", $0.averageSeconds, Int($0.scale * 100)) } ?? ""
                    Log.tools.info("Video: frame \(index + 1, privacy: .public)/\(total, privacy: .public) \(per, privacy: .public) s/frame (encode \(enc, privacy: .public))\(gpuPart, privacy: .public) [\(self.renderer, privacy: .public)]")
                }
                // A few updates a second are plenty for the panel (each one redraws it).
                if wantPreview || Date().timeIntervalSince(lastProgress) > 0.25 || index + 1 == total {
                    lastProgress = Date()
                    progress(.frames, Double(index + 1) / Double(total), wantPreview ? image : nil)
                }
            }
            progress(.finishing, 0.3, nil)
            _ = try await encoder.finish()
        } catch {
            encoder.cancel()
            throw error
        }
        return FramesOutcome(samples: samples, thumbnail: thumbnail)
    }

    /// Photo-based shots: the shot's picture drifting slowly (or the nearest shot's).
    private func drawPicture(_ frame: VideoFrame, in ctx: CGContext, compositor: VideoCompositor) {
        var picture: ShotPicture? = pictures[frame.shotIndex]
        if picture == nil {
            var best: Int = Int.max
            for (i, p) in pictures where Swift.abs(i - frame.shotIndex) < best {
                best = Swift.abs(i - frame.shotIndex)
                picture = p
            }
        }
        guard let p = picture else { return }
        let duration: Double = Swift.max(frame.shot.duration, 0.1)
        let crop = VideoAssembly.kenBurns(imageWidth: Double(p.image.width), imageHeight: Double(p.image.height),
                                          frameWidth: Double(plan.width), frameHeight: Double(plan.height),
                                          progress: frame.local / duration, seed: plan.seed &+ UInt64(frame.shotIndex * 7919))
        compositor.drawCrop(p.image, crop: crop, in: ctx)
    }

    /// Where the lead stands on screen (0 top … 1 bottom), for the miniature blur's sharp band.
    static func leadScreenY(_ frame: VideoFrame, camera: Camera3D?, height: Int) -> Double {
        guard let cam = camera, let lead = frame.lead else { return 0.55 }
        let p = SIMD3<Float>(Float(lead.pose.position.x), Float(lead.pose.position.y + VideoKinds.height(lead.track) * 0.5), Float(lead.pose.position.z))
        guard let s = cam.project(p, width: height * 16 / 9, height: height) else { return 0.55 }
        return Double(s.y) / Double(height)
    }
}

/// Whether this device has a Metal GPU (worked out once).
enum MTLCreateSystemDefaultDeviceAvailable {
    static let value: Bool = MTLCreateSystemDefaultDevice() != nil
}
