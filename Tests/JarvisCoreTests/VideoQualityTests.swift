import XCTest
@testable import JarvisCore

final class VideoQualityTests: XCTestCase {
    private func plan(_ text: String, style: VideoBrief.Style, seconds: Double = 6) -> VideoPlan {
        var brief = VideoBrief.parse(text)
        brief.style = style
        brief.seconds = seconds
        return VideoPlanner.plan(brief)
    }

    /// A busy test picture: a colour gradient with a checker pattern.
    private func pattern(width: Int, height: Int, shift: Int = 0) -> PixelImage {
        var img = PixelImage(width: width, height: height)
        for y in 0..<height {
            for x in 0..<width {
                let checker: Bool = ((x + shift) / 8 + y / 8) % 2 == 0
                let r: Double = Double(x) / Double(width)
                let g: Double = Double(y) / Double(height)
                let b: Double = checker ? 0.85 : 0.15
                img.plot(x, y, VColor(r, g, b, 1))
            }
        }
        return img
    }

    func testFrameStatsDescribeThePicture() {
        let flat = PixelImage(width: 64, height: 36, fill: VColor(0.5, 0.5, 0.5, 1))
        let s: FrameStats = VideoQuality.stats(flat)
        XCTAssertTrue(s.blank)
        XCTAssertEqual(s.meanLuma, 0.5, accuracy: 0.01)
        XCTAssertLessThan(s.contrast, 0.001)
        XCTAssertLessThan(s.colorfulness, 1)
        XCTAssertEqual(s.detail, 0, accuracy: 1e-9)

        let busy: FrameStats = VideoQuality.stats(pattern(width: 160, height: 90))
        XCTAssertFalse(busy.blank)
        XCTAssertGreaterThan(busy.contrast, 0.1)
        XCTAssertGreaterThan(busy.distinctColors, 40)
        XCTAssertGreaterThan(busy.colorfulness, 30)
        XCTAssertGreaterThan(busy.detail, 0.01)

        let black: FrameStats = VideoQuality.stats(PixelImage(width: 32, height: 32, fill: VColor(0, 0, 0, 1)))
        XCTAssertEqual(black.darkFraction, 1, accuracy: 1e-9)
        let white: FrameStats = VideoQuality.stats(PixelImage(width: 32, height: 32, fill: VColor(1, 1, 1, 1)))
        XCTAssertEqual(white.brightFraction, 1, accuracy: 1e-9)

        // Sampling a big frame looks at a grid but gives the same answer.
        let big: FrameStats = VideoQuality.stats(pattern(width: 640, height: 360), maxSamples: 4000)
        let full: FrameStats = VideoQuality.stats(pattern(width: 640, height: 360), maxSamples: 1_000_000)
        XCTAssertEqual(big.meanLuma, full.meanLuma, accuracy: 0.03)
    }

    func testDifferenceMeasuresChange() {
        let a: PixelImage = pattern(width: 96, height: 54)
        XCTAssertEqual(VideoQuality.difference(a, a), 0, accuracy: 1e-12)
        let black = PixelImage(width: 96, height: 54, fill: VColor(0, 0, 0, 1))
        let white = PixelImage(width: 96, height: 54, fill: VColor(1, 1, 1, 1))
        XCTAssertEqual(VideoQuality.difference(black, white), 1, accuracy: 1e-9)
        XCTAssertGreaterThan(VideoQuality.difference(a, pattern(width: 96, height: 54, shift: 8)), 0.05)
        XCTAssertEqual(VideoQuality.difference(a, PixelImage(width: 10, height: 10)), 1)
    }

    func testRenderedVideosPassTheCheck() {
        let cases: [(String, VideoBrief.Style)] = [("a fox running through a forest", .pixel2D), ("a cat chasing a ball in a room", .hd2D),
                                                  ("a rocket launching into space", .toon3D)]
        for (text, style) in cases {
            var p: VideoPlan = plan(text, style: style, seconds: 5)
            p.width = 160
            p.height = 90
            var frames: [(time: Double, image: PixelImage)] = []
            let times: [Double] = VideoQuality.sampleTimes(p, maxCount: 6)
            XCTAssertFalse(times.isEmpty)
            if style == .pixel2D {
                let r = PixelRenderer(plan: p)
                for t in times { frames.append((t, r.render(at: t).resized(width: 160, height: 90))) }
            } else {
                let r = SoftVideoRenderer(plan: p, width: 160, height: 90, style: style)
                for t in times { frames.append((t, r.render(at: t))) }
            }
            let audio: AudioStats = VideoSoundtrack.render(p, sampleRate: 8000).stats
            let report: VideoQuality.Report = VideoQuality.check(p, frames: frames, audio: audio)
            XCTAssertTrue(report.passed, "\(text) [\(style)]: \(report.summary(korean: false))")
            XCTAssertFalse(report.issues.contains { $0.kind == .blank || $0.kind == .frozen }, report.summary(korean: false))
            XCTAssertEqual(report.frames.count, frames.count)
        }
    }

    func testProblemsAreFoundAndExplained() {
        var p: VideoPlan = plan("a dog running on a beach", style: .flat2D, seconds: 6)
        p.width = 96
        p.height = 54
        let times: [Double] = VideoQuality.sampleTimes(p)
        XCTAssertGreaterThanOrEqual(times.count, 2)

        // Every frame the same flat grey: blank, and (since the dog runs) frozen.
        let grey = PixelImage(width: 96, height: 54, fill: VColor(0.4, 0.4, 0.4, 1))
        let blank: VideoQuality.Report = VideoQuality.check(p, frames: times.map { ($0, grey) }, audio: nil)
        XCTAssertFalse(blank.passed)
        XCTAssertTrue(blank.issues.contains { $0.kind == .blank })
        XCTAssertTrue(blank.issues.contains { $0.kind == .frozen })
        XCTAssertTrue(blank.fixes.contains(.rerender))
        XCTAssertTrue(blank.summary(korean: true).contains("빈 화면"))
        XCTAssertTrue(blank.summary(korean: false).contains("blank frame"))

        // A detailed picture almost too dark to see: too dark, with an exposure fix that
        // brightens it.
        let dark: PixelImage = VideoQuality.exposed(pattern(width: 96, height: 54), gain: 0.002)
        XCTAssertLessThan(VideoQuality.stats(dark).meanLuma, 0.05)
        let darkReport: VideoQuality.Report = VideoQuality.check(p, frames: times.enumerated().map { (i, t) in
            (t, VideoQuality.exposed(pattern(width: 96, height: 54, shift: i * 3), gain: 0.002))
        }, audio: nil)
        XCTAssertTrue(darkReport.issues.contains { $0.kind == .tooDark }, darkReport.summary(korean: false))
        let gain: Double = VideoQuality.exposureGain(darkReport)
        XCTAssertGreaterThan(gain, 1.5)
        let fixed: FrameStats = VideoQuality.stats(VideoQuality.exposed(dark, gain: gain))
        XCTAssertGreaterThan(fixed.meanLuma, VideoQuality.stats(dark).meanLuma * 1.5)
        XCTAssertLessThan(fixed.brightFraction, 0.5)

        // Wrong size and a broken soundtrack.
        let small = PixelImage(width: 50, height: 50, fill: VColor(0.2, 0.6, 0.3, 1))
        let silent = AudioStats(duration: 6, peak: 0.001, rms: 0.0001, silentFraction: 1, clipped: 0, finite: true)
        let broken: VideoQuality.Report = VideoQuality.check(p, frames: [(times[0], small)], audio: silent)
        XCTAssertTrue(broken.issues.contains { $0.kind == .badSize })
        XCTAssertTrue(broken.issues.contains { $0.kind == .silentAudio })
        XCTAssertTrue(broken.fixes.contains(.remixAudio))
        XCTAssertLessThan(broken.score, 60)

        let clipped = AudioStats(duration: 6, peak: 1, rms: 0.3, silentFraction: 0, clipped: 500, finite: true)
        let loud: VideoQuality.Report = VideoQuality.check(p, frames: [], audio: clipped)
        XCTAssertTrue(loud.issues.contains { $0.kind == .clippedAudio })
        XCTAssertTrue(loud.passed, "clipping alone is a warning: \(loud.summary(korean: false))")
        let nan = AudioStats(duration: 6, peak: 0, rms: 0, silentFraction: 0, clipped: 0, finite: false)
        XCTAssertFalse(VideoQuality.check(p, frames: [], audio: nan).passed)
    }

    func testFadesAreNotMistakenForDarkFrames() {
        var p: VideoPlan = plan("a whale swimming in the ocean", style: .flat2D, seconds: 6)
        p.width = 64
        p.height = 36
        // The very start fades in from black: a black frame there is expected.
        let black = PixelImage(width: 64, height: 36, fill: VColor(0, 0, 0, 1))
        XCTAssertGreaterThan(p.fade(at: 0.02).amount, 0.25)
        let report: VideoQuality.Report = VideoQuality.check(p, frames: [(0.02, black)], audio: nil)
        XCTAssertFalse(report.issues.contains { $0.kind == .blank || $0.kind == .tooDark }, report.summary(korean: false))
    }

    func testExposureKeepsBlackAndRollsOffHighlights() {
        let img: PixelImage = pattern(width: 32, height: 32)
        XCTAssertEqual(VideoQuality.exposed(img, gain: 1), img)
        let bright: PixelImage = VideoQuality.exposed(img, gain: 4)
        let black = PixelImage(width: 4, height: 4, fill: VColor(0, 0, 0, 1))
        XCTAssertEqual(VideoQuality.exposed(black, gain: 3).pixel(1, 1).r, 0)
        // Brighter on average, but the shoulder keeps most pixels below full white.
        XCTAssertGreaterThan(VideoQuality.stats(bright).meanLuma, VideoQuality.stats(img).meanLuma)
        XCTAssertLessThan(VideoQuality.stats(bright).brightFraction, 0.5)
        // Alpha is never touched.
        XCTAssertEqual(bright.pixel(3, 3).a, img.pixel(3, 3).a)
    }
}
