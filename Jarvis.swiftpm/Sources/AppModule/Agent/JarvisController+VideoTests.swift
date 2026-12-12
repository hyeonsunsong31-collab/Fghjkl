import KyoraCore
import Foundation
import AVFoundation
import os

// CI only: compiled into the -D KYORA_CI builds, left out of the iPad's own build.
#if KYORA_CI
/// CI (`-JarvisVideoTest YES`): videos made the way a user asks for them — typed requests go
/// through the grammar to the video studio — in every style, one from real photographs and
/// one change said without the word "video"; each file is opened and measured.
extension JarvisController {
    func runVideoTest() {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let self else { return }
            let studio = VideoStudio.shared
            let cases: [(String, VideoBrief.Style)] = [
                ("make a 2 second 3D animation of a fox running in a forest at 480p 24 fps", .toon3D),
                ("make a 2 second realistic video of a car driving through a city at night at 480p 24 fps", .realistic),
                ("make a 2 second HD-2D video of a knight walking to a castle at 480p 24 fps", .hd2D),
                ("make a 2 second pixel art video of a cat chasing a ball in a meadow at 480p 24 fps", .pixel2D),
                ("make a 3 second 2D cartoon video of a dog playing on a beach with narration at 480p 24 fps", .flat2D),
            ]
            for (text, style) in cases {
                self.submit(text, modality: .text)
                let result: VideoResult? = await Self.waitForVideo(studio)
                await Self.logVideo(result, expected: style.rawValue, studio: studio)
            }
            // A change said without "video": routed to the last video.
            self.submit("now make it at night", modality: .text)
            let edited: VideoResult? = await Self.waitForVideo(studio)
            let night: Bool = studio.plan?.shots.allSatisfy { $0.timeOfDay == "night" } ?? false
            Log.agent.info("Video test: edit night=\(night, privacy: .public) style=\(edited?.style.rawValue ?? "none", privacy: .public)")
            // Real photographs from the open archives (the runner has internet).
            self.submit("make a 2 second video of ocean waves with real photos at 480p 24 fps", modality: .text)
            let photos: VideoResult? = await Self.waitForVideo(studio)
            await Self.logVideo(photos, expected: "photographs", studio: studio)
            Log.agent.info("Video test: credits=\(photos?.credits.count ?? 0, privacy: .public)")
            Log.agent.info("Video test: finished")
        }
    }

    /// Waits for the studio to start a job and finish it.
    private static func waitForVideo(_ studio: VideoStudio) async -> VideoResult? {
        var started: Bool = false
        for _ in 0..<160 {
            if studio.isWorking {
                started = true
                break
            }
            try? await Task.sleep(nanoseconds: 125_000_000)
        }
        guard started else { return nil }
        for _ in 0..<2400 {
            if !studio.isWorking { break }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        return studio.phase == .done ? studio.current : nil
    }

    private static func logVideo(_ result: VideoResult?, expected: String, studio: VideoStudio) async {
        guard let r = result else {
            let phase: String = "\(studio.phase)"
            Log.agent.info("Video test: expected=\(expected, privacy: .public) phase=\(phase, privacy: .public) message=\(studio.message, privacy: .public)")
            return
        }
        let asset = AVURLAsset(url: r.url)
        let duration: Double = ((try? await asset.load(.duration)) ?? .zero).seconds
        let video: [AVAssetTrack] = (try? await asset.loadTracks(withMediaType: .video)) ?? []
        let audio: [AVAssetTrack] = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        var size: CGSize = .zero
        if let track = video.first { size = (try? await track.load(.naturalSize)) ?? .zero }
        let bytes: Int = ((try? FileManager.default.attributesOfItem(atPath: r.url.path)[.size]) as? NSNumber)?.intValue ?? 0
        let match: Bool = r.style.rawValue == expected || r.renderer == expected
        let line: String = String(format: "duration=%.2f size=%ldx%ld tracks=%ld/%ld bytes=%ld made=%.1fs", duration, Int(size.width), Int(size.height),
                                  video.count, audio.count, bytes, r.renderSeconds)
        Log.agent.info("Video test: expected=\(expected, privacy: .public) style=\(r.style.rawValue, privacy: .public) match=\(match, privacy: .public) renderer=\(r.renderer, privacy: .public) score=\(r.score, privacy: .public) passed=\(r.passed, privacy: .public) \(line, privacy: .public)")
        Log.agent.info("Video test: report \(r.report, privacy: .public)")
    }
}
#endif
