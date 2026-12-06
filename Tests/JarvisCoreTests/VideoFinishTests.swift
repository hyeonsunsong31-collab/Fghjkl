import XCTest
@testable import JarvisCore

final class VideoFinishTests: XCTestCase {
    private func scene(_ w: Int, _ h: Int) -> PixelImage {
        var img = PixelImage(width: w, height: h)
        for y in 0..<h {
            for x in 0..<w {
                let checker: Bool = (x / 16 + y / 16) % 2 == 0
                let bright: Bool = x > w / 2 - 20 && x < w / 2 + 20 && y > h / 2 - 20 && y < h / 2 + 20
                let c: VColor = bright ? VColor(1, 0.98, 0.9, 1) : (checker ? VColor(0.2, 0.5, 0.3, 1) : VColor(0.35, 0.3, 0.6, 1))
                img.plot(x, y, c)
            }
        }
        return img
    }

    func testFinishGradesBlursAndGlows() {
        let base: PixelImage = scene(320, 180)
        // The miniature look: the top row is blurred (checker contrast falls), the subject's row stays sharp.
        var hd: PixelImage = base
        VideoFinish.apply(to: &hd, look: Look3D(toonBands: 0, outline: 0, specular: 0, rim: 0, saturation: 1, contrast: 1, bloom: 0,
                                                vignette: 0, grain: 0, tiltShift: 1, linear: true), focusY: 0.5)
        func rowContrast(_ img: PixelImage, _ y: Int) -> Double {
            var lo: Double = 1
            var hi: Double = 0
            for x in 20..<100 {
                let l: Double = img.color(x, y).luminance
                lo = Swift.min(lo, l)
                hi = Swift.max(hi, l)
            }
            return hi - lo
        }
        XCTAssertLessThan(rowContrast(hd, 4), rowContrast(base, 4) * 0.6, "the top should be soft")
        XCTAssertGreaterThan(rowContrast(hd, 90), rowContrast(base, 90) * 0.6, "the subject's row should stay sharp")
        // Bloom: light spills around the bright square.
        var real: PixelImage = base
        VideoFinish.apply(to: &real, look: Look3D(toonBands: 0, outline: 0, specular: 0, rim: 0, saturation: 1, contrast: 1, bloom: 1,
                                                  vignette: 0, grain: 0, tiltShift: 0, linear: true), focusY: 0.5)
        XCTAssertGreaterThan(real.color(160 + 26, 90).luminance, base.color(160 + 26, 90).luminance + 0.01)
        // Vignette darkens the corners, not the middle.
        var vig: PixelImage = base
        VideoFinish.apply(to: &vig, look: Look3D(toonBands: 0, outline: 0, specular: 0, rim: 0, saturation: 1, contrast: 1, bloom: 0,
                                                 vignette: 0.5, grain: 0, tiltShift: 0, linear: true), focusY: 0.5)
        XCTAssertLessThan(vig.color(1, 1).luminance, base.color(1, 1).luminance - 0.02)
        XCTAssertEqual(vig.color(160, 90).luminance, base.color(160, 90).luminance, accuracy: 0.01)
        // A neutral look changes nothing.
        var same: PixelImage = base
        VideoFinish.apply(to: &same, look: Look3D(toonBands: 0, outline: 0, specular: 0, rim: 0, saturation: 1, contrast: 1, bloom: 0,
                                                  vignette: 0, grain: 0, tiltShift: 0, linear: true), focusY: 0.5)
        XCTAssertEqual(VideoQuality.difference(same, base), 0, accuracy: 0.002)
    }

    func testFinishIsFastEnoughForVideo() {
        var img: PixelImage = scene(852, 480)
        let start = Date()
        VideoFinish.apply(to: &img, look: .hd2D, focusY: 0.55)
        let seconds: Double = Date().timeIntervalSince(start)
        print("VideoFinish 852x480 hd2D: \(seconds) s")
        // A debug build on a slow machine still finishes a frame well under a second.
        XCTAssertLessThan(seconds, 1.5)
    }
}
