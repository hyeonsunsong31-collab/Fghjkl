import XCTest
@testable import JarvisCore

final class VideoRenderTests: XCTestCase {
    static let kinds: [String] = ["cat", "dog", "bird", "fish", "whale", "dolphin", "shark", "rabbit", "fox", "bear", "penguin", "frog", "butterfly",
                                  "turtle", "horse", "unicorn", "dinosaur", "dragon", "slime", "monster", "ghost", "robot", "astronaut", "knight",
                                  "wizard", "princess", "ninja", "girl", "boy", "people", "car", "truck", "bus", "train", "bicycle", "motorcycle",
                                  "airplane", "helicopter", "rocket", "spaceship", "boat", "submarine", "balloon", "ball", "kite", "star", "planet",
                                  "flower", "tree", "house", "castle"]
    static let settings: [String] = ["space", "moon", "mars", "underwater", "beach", "ocean", "lake", "forest", "mountains", "desert", "snow",
                                     "city", "village", "castle", "dungeon", "volcano", "sky", "road", "room", "meadow"]

    private func plan(_ text: String, style: VideoBrief.Style, seconds: Double = 6) -> VideoPlan {
        var brief = VideoBrief.parse(text)
        brief.style = style
        brief.seconds = seconds
        return VideoPlanner.plan(brief)
    }

    /// Distinct colours in an image, sampled on a grid.
    private func variety(_ img: PixelImage) -> Int {
        var seen: Set<UInt32> = []
        for y in stride(from: 0, to: img.height, by: 3) {
            for x in stride(from: 0, to: img.width, by: 3) {
                let c = img.color(x, y)
                let key: UInt32 = UInt32(c.r * 31) << 10 | UInt32(c.g * 31) << 5 | UInt32(c.b * 31)
                seen.insert(key)
            }
        }
        return seen.count
    }

    private func meanDifference(_ a: PixelImage, _ b: PixelImage) -> Double {
        var sum: Double = 0
        var n: Int = 0
        for y in stride(from: 0, to: a.height, by: 2) {
            for x in stride(from: 0, to: a.width, by: 2) {
                let p = a.color(x, y)
                let q = b.color(x, y)
                sum += Swift.abs(p.r - q.r) + Swift.abs(p.g - q.g) + Swift.abs(p.b - q.b)
                n += 1
            }
        }
        return sum / Double(Swift.max(n, 1))
    }

    func testEveryCharacterDrawsInBothFlatStyles() {
        for kind in Self.kinds {
            let p: VideoPlan = plan("a \(kind) in a meadow", style: .pixel2D)
            XCTAssertTrue(p.shots.contains { $0.actors.contains { $0.kind == kind } }, "\(kind) is missing from the plan")
            let pixel = PixelRenderer(plan: p)
            let img: PixelImage = pixel.render(at: p.duration * 0.4)
            XCTAssertGreaterThan(variety(img), 12, "pixel \(kind) frame is flat")

            let fp: VideoPlan = plan("a \(kind) in a meadow", style: .flat2D)
            let flat = FlatRenderer(plan: fp, width: 192, height: 108)
            let canvas: FlatCanvas = flat.render(at: fp.duration * 0.4)
            XCTAssertGreaterThan(canvas.ops.count, 20, "flat \(kind) has almost nothing drawn")
            let raster: PixelImage = FlatRaster.render(canvas.ops, width: 192, height: 108, supersample: 1)
            XCTAssertGreaterThan(variety(raster), 12, "flat \(kind) frame is flat")
        }
    }

    func testEverySettingDrawsInBothFlatStyles() {
        for setting in Self.settings {
            let request: String = setting == "space" ? "a rocket flying in space" : "a cat walking, setting \(setting)"
            var brief = VideoBrief.parse(request)
            brief.setting = setting
            brief.seconds = 5
            for style in [VideoBrief.Style.pixel2D, .flat2D] {
                brief.style = style
                let p: VideoPlan = VideoPlanner.plan(brief)
                let img: PixelImage
                if style == .pixel2D {
                    img = PixelRenderer(plan: p).render(at: 2)
                } else {
                    img = FlatRaster.render(FlatRenderer(plan: p, width: 192, height: 108).render(at: 2).ops, width: 192, height: 108, supersample: 1)
                }
                XCTAssertGreaterThan(variety(img), 8, "\(style) \(setting) frame is flat")
                // The picture is not one colour top to bottom (sky and ground differ, or a room has walls and floor).
                let top = img.color(img.width / 2, 2)
                let bottom = img.color(img.width / 2, img.height - 3)
                let d: Double = Swift.abs(top.r - bottom.r) + Swift.abs(top.g - bottom.g) + Swift.abs(top.b - bottom.b)
                XCTAssertGreaterThan(d, 0.04, "\(style) \(setting): top and bottom look the same")
            }
        }
    }

    func testFramesMoveOverTime() {
        for style in [VideoBrief.Style.pixel2D, .flat2D] {
            let p: VideoPlan = plan("a dog running in a park", style: style)
            func frame(_ t: Double) -> PixelImage {
                if style == .pixel2D { return PixelRenderer(plan: p).render(at: t) }
                return FlatRaster.render(FlatRenderer(plan: p, width: 192, height: 108).render(at: t).ops, width: 192, height: 108, supersample: 1)
            }
            let a: PixelImage = frame(1.0)
            let b: PixelImage = frame(1.5)
            XCTAssertGreaterThan(meanDifference(a, b), 0.004, "\(style): nothing moves")
            XCTAssertEqual(meanDifference(frame(1.0), a), 0, accuracy: 1e-9, "\(style): the same moment must render the same")
        }
    }

    func testFlatCameraKeepsTheLeadBigAndInFrame() {
        for text in ["a red car racing a blue car in the city", "a cat chasing a ball in a meadow", "a rocket launching into space",
                     "a knight fighting a dragon at the castle", "a bird flying in the sky"] {
            var brief = VideoBrief.parse(text)
            brief.seconds = 8
            let p: VideoPlan = VideoPlanner.plan(brief)
            for k in 0..<8 {
                let frame = VideoFrame.make(p, at: p.duration * (Double(k) + 0.5) / 8)
                guard let lead = frame.lead else { continue }
                let cam: StageCamera = frame.flatCamera(width: 320, height: 180, maxPitch: 9)
                let info: VideoKinds.Info = VideoKinds.info(lead.track.kind)
                let size: Double = Swift.max(info.height, info.length * 0.5) * lead.track.scale
                guard let foot = cam.project(lead.pose.position) else { XCTFail("\(text): lead behind the camera"); continue }
                XCTAssertGreaterThanOrEqual(size * foot.scale, 180 * 0.1 * 0.9, "\(text) at \(k): lead too small")
                XCTAssertTrue(foot.x > -40 && foot.x < 360, "\(text) at \(k): lead off screen at x \(foot.x)")
            }
        }
    }

    func testPlaceAfterPrepositionBecomesTheSetting() {
        let a = VideoBrief.parse("2D animation of a knight fighting a dragon at the castle")
        XCTAssertEqual(a.setting, "castle")
        XCTAssertEqual(a.actors.map { $0.kind }, ["knight", "dragon"])
        let b = VideoBrief.parse("a dragon attacking the castle")
        XCTAssertTrue(b.actors.contains { $0.kind == "castle" }, "the castle is what is attacked here")
        let c = VideoBrief.parse("a cat playing inside the house")
        XCTAssertEqual(c.setting, "room")
    }
}
