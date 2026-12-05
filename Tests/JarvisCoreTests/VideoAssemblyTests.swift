import XCTest
@testable import JarvisCore

final class VideoAssemblyTests: XCTestCase {
    func testTextBoxesStayOnTheFrame() {
        for (w, h) in [(1280, 720), (720, 1280), (1080, 1080), (854, 480)] {
            for kind in [TextOverlay.Kind.title, .caption, .subtitle, .credit] {
                let box = VideoAssembly.layout(kind, width: w, height: h)
                XCTAssertGreaterThanOrEqual(box.x, 0)
                XCTAssertGreaterThanOrEqual(box.y, 0)
                XCTAssertLessThanOrEqual(box.x + box.width, Double(w) + 0.001, "\(kind) \(w)x\(h)")
                XCTAssertLessThanOrEqual(box.y + box.height, Double(h) + 0.001, "\(kind) \(w)x\(h)")
                XCTAssertGreaterThan(box.fontSize, 10, "\(kind) text is too small at \(w)x\(h)")
            }
        }
        let title = VideoAssembly.layout(.title, width: 1280, height: 720)
        let subtitle = VideoAssembly.layout(.subtitle, width: 1280, height: 720)
        XCTAssertGreaterThan(title.fontSize, subtitle.fontSize)
        XCTAssertGreaterThan(subtitle.y, title.y, "subtitles sit below the title")
        XCTAssertTrue(subtitle.outline)
        XCTAssertTrue(VideoAssembly.layout(.caption, width: 1280, height: 720).backdrop)
    }

    func testLongTextIsWrappedAndCut() {
        let box = VideoAssembly.layout(.subtitle, width: 1280, height: 720)
        let lines = VideoAssembly.wrap("Once upon a time a little fox ran through the whole enormous forest looking for the brightest star in the sky above the hills", box: box)
        XCTAssertLessThanOrEqual(lines.count, box.maxLines)
        XCTAssertTrue(lines.last?.hasSuffix("…") ?? false)
        XCTAssertEqual(VideoAssembly.wrap("Short", box: box), ["Short"])
        // Hangul is wide: fewer syllables fit on a line.
        let korean = VideoAssembly.wrap("옛날 옛적에 작은 여우가 커다란 숲 속을 달려 하늘에서 가장 밝은 별을 찾아 떠났습니다", box: box)
        XCTAssertGreaterThan(korean.count, 1)
        XCTAssertEqual(VideoAssembly.width(of: "가나"), 3.6, accuracy: 1e-9)
        XCTAssertEqual(VideoAssembly.width(of: "ab"), 2, accuracy: 1e-9)
        // Explicit line breaks are kept.
        XCTAssertEqual(VideoAssembly.wrap("One\nTwo", box: VideoAssembly.layout(.credit, width: 1280, height: 720)), ["One", "Two"])
    }

    func testKenBurnsFillsTheFrameInsideThePicture() {
        for seed in UInt64(1)...UInt64(40) {
            for (iw, ih) in [(4000.0, 3000.0), (1200.0, 1800.0), (1920.0, 1080.0)] {
                var previous: (x: Double, y: Double, width: Double, height: Double)? = nil
                for step in 0...10 {
                    let p: Double = Double(step) / 10
                    let r = VideoAssembly.kenBurns(imageWidth: iw, imageHeight: ih, frameWidth: 1280, frameHeight: 720, progress: p, seed: seed)
                    XCTAssertGreaterThanOrEqual(r.x, -1e-6)
                    XCTAssertGreaterThanOrEqual(r.y, -1e-6)
                    XCTAssertLessThanOrEqual(r.x + r.width, iw + 1e-6)
                    XCTAssertLessThanOrEqual(r.y + r.height, ih + 1e-6)
                    XCTAssertEqual(r.width / r.height, 1280.0 / 720.0, accuracy: 1e-6)
                    if let q = previous {
                        // Smooth: no jumps between neighbouring moments.
                        XCTAssertLessThan(Swift.abs(r.x - q.x), iw * 0.08)
                        XCTAssertLessThan(Swift.abs(r.width - q.width), iw * 0.04)
                    }
                    previous = r
                }
                let a = VideoAssembly.kenBurns(imageWidth: iw, imageHeight: ih, frameWidth: 1280, frameHeight: 720, progress: 0, seed: seed)
                let b = VideoAssembly.kenBurns(imageWidth: iw, imageHeight: ih, frameWidth: 1280, frameHeight: 720, progress: 1, seed: seed)
                XCTAssertNotEqual(a.width, b.width, "the picture should move")
            }
        }
    }

    func testCreditsNameEveryItemOnce() {
        let licence = MediaLicense.parse("CC BY 4.0")
        func item(_ id: String, _ title: String) -> MediaItem {
            MediaItem(provider: .wikimedia, kind: .image, id: id, title: title, creator: "Ann", license: licence, pageURL: "p", mediaURL: "m",
                      thumbnailURL: "", width: 0, height: 0)
        }
        let credits = VideoAssembly.creditOverlays([item("1", "Fox"), item("2", "Forest"), item("1", "Fox")], duration: 10, korean: false)
        XCTAssertEqual(credits.count, 1)
        XCTAssertEqual(credits[0].kind, .credit)
        XCTAssertEqual(credits[0].end, 10)
        XCTAssertGreaterThan(credits[0].start, 6)
        let lines = credits[0].text.components(separatedBy: "\n")
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines[0], "Photographs and footage")
        XCTAssertTrue(lines[1].contains("Fox") && lines[1].contains("CC BY 4.0"))
        let many = VideoAssembly.creditOverlays((0..<12).map { item(String($0), "Photo \($0)") }, duration: 8, korean: true)
        XCTAssertTrue(many[0].text.hasPrefix("사진·영상 출처"))
        XCTAssertTrue(many[0].text.hasSuffix("외 4건"))
        XCTAssertTrue(VideoAssembly.creditOverlays([], duration: 8, korean: false).isEmpty)
    }

    func testEstimatesAndNames() {
        var brief = VideoBrief.parse("a fox running in a forest")
        brief.seconds = 8
        brief.style = .toon3D
        let plan: VideoPlan = VideoPlanner.plan(brief)
        let gpu: Double = VideoAssembly.estimatedSeconds(plan, gpu3D: true)
        let cpu: Double = VideoAssembly.estimatedSeconds(plan, gpu3D: false)
        XCTAssertGreaterThan(gpu, 2)
        XCTAssertLessThan(gpu, 120)
        XCTAssertGreaterThan(cpu, gpu * 5)
        var pixelBrief = brief
        pixelBrief.style = .pixel2D
        XCTAssertLessThan(VideoAssembly.estimatedSeconds(VideoPlanner.plan(pixelBrief), gpu3D: false), cpu)

        var parts = DateComponents()
        parts.year = 2026; parts.month = 12; parts.day = 5; parts.hour = 9; parts.minute = 7
        parts.timeZone = TimeZone(identifier: "UTC")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let date: Date = calendar.date(from: parts)!
        let name: String = VideoAssembly.fileName(title: "Fox: the \"Night\" Run/2", date: date)
        XCTAssertFalse(name.contains(":") || name.contains("/") || name.contains("\""))
        XCTAssertTrue(name.hasSuffix("Fox the Night Run2"))
        XCTAssertTrue(VideoAssembly.fileName(title: "   ", date: date).hasSuffix("Jarvis video"))

        XCTAssertEqual(VideoAssembly.softRenderSize(width: 1280, height: 720).height, 360)
        XCTAssertEqual(VideoAssembly.softRenderSize(width: 1280, height: 720).width, 640)
        XCTAssertEqual(VideoAssembly.softRenderSize(width: 640, height: 360).width, 640)
        XCTAssertEqual(VideoAssembly.softRenderSize(width: 1080, height: 1920).width, 360)
    }

    func testEditsOfTheLastVideo() {
        let g = CommandGrammar()
        func edit(_ text: String, space: Bool = false) -> Bool {
            VideoRouting.isVideoEdit(text, parsed: g.parse(text), hasVideo: true, spaceOpen: space)
        }
        XCTAssertTrue(edit("make it longer"))
        XCTAssertTrue(edit("now make it at night"))
        XCTAssertTrue(edit("change it to pixel art"))
        XCTAssertTrue(edit("3D로 바꿔줘"))
        XCTAssertTrue(edit("밤으로 바꿔줘"))
        XCTAssertTrue(edit("더 길게 해줘"))
        XCTAssertTrue(edit("add a dog too"))
        // Not edits: other commands, or nothing made yet.
        XCTAssertFalse(edit("play some music"))
        XCTAssertFalse(edit("what time is it"))
        XCTAssertFalse(edit("open settings"))
        XCTAssertFalse(VideoRouting.isVideoEdit("make it longer", parsed: g.parse("make it longer"), hasVideo: false, spaceOpen: false))
        // The grammar already handles sentences that say "video".
        XCTAssertFalse(edit("make the video longer"))
        // With the workspace open, design changes stay with the design.
        XCTAssertFalse(edit("make the wheels gold", space: true))
    }
}
