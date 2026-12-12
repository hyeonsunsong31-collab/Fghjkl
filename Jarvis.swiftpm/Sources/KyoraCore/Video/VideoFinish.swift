import Foundation

/// The camera finish of the 3D looks — colour grade, vignette, bloom and the miniature
/// (tilt-shift) blur — done on the CPU, in place, on an opaque 8-bit picture. The blurs work
/// on a quarter-size copy, so a 720p frame costs a few dozen milliseconds and no GPU time
/// (a busy or virtual GPU made the same work take seconds).
public enum VideoFinish {
    /// `px` holds `height` rows of `bytesPerRow` bytes, 4 bytes a pixel; `bgra` tells whether
    /// blue comes first (the encoder's buffers) or red (the core's pictures).
    public static func apply(_ px: UnsafeMutablePointer<UInt8>, width w: Int, height h: Int, bytesPerRow: Int, look: Look3D,
                      focusY: Double, bgra: Bool) {
        guard w > 3, h > 3 else { return }
        let ri: Int = bgra ? 2 : 0
        let bi: Int = bgra ? 0 : 2
        let needSmall: Bool = look.bloom > 0.001 || look.tiltShift > 0.001
        let f: Int = 4
        let sw: Int = (w + f - 1) / f
        let sh: Int = (h + f - 1) / f
        var soft = [Float]()
        var glow = [Float]()
        if needSmall {
            // Quarter-size copy: the average of every 4×4 block (every other pixel of it).
            var small = [Float](repeating: 0, count: sw * sh * 3)
            small.withUnsafeMutableBufferPointer { (s: inout UnsafeMutableBufferPointer<Float>) in
                var by: Int = 0
                while by < sh {
                    var bx: Int = 0
                    while bx < sw {
                        var r: Float = 0
                        var g: Float = 0
                        var b: Float = 0
                        var n: Float = 0
                        var yy: Int = by * f
                        let yEnd: Int = Swift.min(by * f + f, h)
                        while yy < yEnd {
                            let row: UnsafeMutablePointer<UInt8> = px + yy * bytesPerRow
                            var xx: Int = bx * f
                            let xEnd: Int = Swift.min(bx * f + f, w)
                            while xx < xEnd {
                                let p: UnsafeMutablePointer<UInt8> = row + xx * 4
                                r += Float(p[ri])
                                g += Float(p[1])
                                b += Float(p[bi])
                                n += 1
                                xx += 2
                            }
                            yy += 2
                        }
                        let k: Int = (by * sw + bx) * 3
                        let inv: Float = 1 / (Swift.max(n, 1) * 255)
                        s[k] = r * inv
                        s[k + 1] = g * inv
                        s[k + 2] = b * inv
                        bx += 1
                    }
                    by += 1
                }
            }
            if look.tiltShift > 0.001 {
                soft = small
                boxBlur(&soft, width: sw, height: sh, radius: 2)
                boxBlur(&soft, width: sw, height: sh, radius: 2)
            }
            if look.bloom > 0.001 {
                // Only what is brighter than the threshold glows.
                glow = small
                // Display values: only real highlights (lamps, sun glints, snow in sun) glow.
                let threshold: Float = 0.85
                var i: Int = 0
                let n: Int = sw * sh
                func keepHighlights(_ g: inout UnsafeMutableBufferPointer<Float>) {
                    while i < n {
                        let k: Int = i * 3
                        let lum: Float = 0.2126 * g[k] + 0.7152 * g[k + 1] + 0.0722 * g[k + 2]
                        let keep: Float = lum > threshold ? (lum - threshold) / Swift.max(lum, 1e-4) : 0
                        g[k] *= keep
                        g[k + 1] *= keep
                        g[k + 2] *= keep
                        i += 1
                    }
                }
                glow.withUnsafeMutableBufferPointer { (g: inout UnsafeMutableBufferPointer<Float>) -> Void in keepHighlights(&g) }
                boxBlur(&glow, width: sw, height: sh, radius: 3)
                boxBlur(&glow, width: sw, height: sh, radius: 3)
            }
        }
        let sat: Float = look.saturation
        let contrast: Float = look.contrast
        let vignette: Float = look.vignette
        let bloom: Float = look.bloom * 0.6
        let tilt: Float = Swift.min(look.tiltShift, 1)
        let focus: Float = Float(focusY.clamped(0.2, 0.85))
        let fw: Float = Float(w)
        let fh: Float = Float(h)
        func finishRows(_ sp: UnsafeBufferPointer<Float>, _ gp: UnsafeBufferPointer<Float>) {
            var y: Int = 0
            while y < h {
                let row: UnsafeMutablePointer<UInt8> = px + y * bytesPerRow
                let v: Float = Float(y) / fh
                // A wide sharp band around the subject, softening towards the top and
                // bottom like a miniature photographed close up.
                var kTilt: Float = 0
                if tilt > 0 {
                    let d: Float = Swift.abs(v - focus)
                    let t: Float = Swift.min(Swift.max((d - 0.22) / 0.3, 0), 1)
                    kTilt = t * t * (3 - 2 * t) * tilt
                }
                let dy: Float = v - 0.5
                // Rows of the small pictures to blend between.
                let syf: Float = Swift.max((Float(y) + 0.5) / Float(f) - 0.5, 0)
                let sy0: Int = Swift.min(Int(syf), sh - 1)
                let sy1: Int = Swift.min(sy0 + 1, sh - 1)
                let wy: Float = syf - Float(sy0)
                let sampleSmall: Bool = kTilt > 0.01 || bloom > 0.001
                var x: Int = 0
                while x < w {
                    let p: UnsafeMutablePointer<UInt8> = row + x * 4
                    var r: Float = Float(p[ri]) / 255
                    var g: Float = Float(p[1]) / 255
                    var b: Float = Float(p[bi]) / 255
                    if sampleSmall {
                        let sxf: Float = Swift.max((Float(x) + 0.5) / Float(f) - 0.5, 0)
                        let sx0: Int = Swift.min(Int(sxf), sw - 1)
                        let sx1: Int = Swift.min(sx0 + 1, sw - 1)
                        let wx: Float = sxf - Float(sx0)
                        let a00: Float = (1 - wx) * (1 - wy)
                        let a10: Float = wx * (1 - wy)
                        let a01: Float = (1 - wx) * wy
                        let a11: Float = wx * wy
                        let k00: Int = (sy0 * sw + sx0) * 3
                        let k10: Int = (sy0 * sw + sx1) * 3
                        let k01: Int = (sy1 * sw + sx0) * 3
                        let k11: Int = (sy1 * sw + sx1) * 3
                        if kTilt > 0.01 && sp.count > 0 {
                            let br: Float = bilerp(sp, k00, k10, k01, k11, a00, a10, a01, a11)
                            let bg: Float = bilerp(sp, k00 + 1, k10 + 1, k01 + 1, k11 + 1, a00, a10, a01, a11)
                            let bb: Float = bilerp(sp, k00 + 2, k10 + 2, k01 + 2, k11 + 2, a00, a10, a01, a11)
                            r += (br - r) * kTilt
                            g += (bg - g) * kTilt
                            b += (bb - b) * kTilt
                        }
                        if bloom > 0.001 && gp.count > 0 {
                            let gr: Float = bilerp(gp, k00, k10, k01, k11, a00, a10, a01, a11)
                            let gg: Float = bilerp(gp, k00 + 1, k10 + 1, k01 + 1, k11 + 1, a00, a10, a01, a11)
                            let gb: Float = bilerp(gp, k00 + 2, k10 + 2, k01 + 2, k11 + 2, a00, a10, a01, a11)
                            r += gr * bloom
                            g += gg * bloom
                            b += gb * bloom
                        }
                    }
                    let lum: Float = 0.2126 * r + 0.7152 * g + 0.0722 * b
                    r = (lum + (r - lum) * sat - 0.5) * contrast + 0.5
                    g = (lum + (g - lum) * sat - 0.5) * contrast + 0.5
                    b = (lum + (b - lum) * sat - 0.5) * contrast + 0.5
                    if vignette > 0 {
                        let dx: Float = (Float(x) / fw - 0.5) * 1.6
                        let e: Float = dx * dx + dy * dy
                        let t: Float = Swift.min(Swift.max((e - 0.25) / 0.5, 0), 1)
                        let m: Float = 1 - vignette * t * t * (3 - 2 * t)
                        r *= m
                        g *= m
                        b *= m
                    }
                    p[ri] = unitByte(r)
                    p[1] = unitByte(g)
                    p[bi] = unitByte(b)
                    x += 1
                }
                y += 1
            }
        }
        soft.withUnsafeBufferPointer { (sp: UnsafeBufferPointer<Float>) -> Void in glow.withUnsafeBufferPointer { (gp: UnsafeBufferPointer<Float>) -> Void in finishRows(sp, gp) } }
    }

    /// Bilinear blend of four samples (typed steps: the one-line sum was slow to type-check).
    @inline(__always)
    public static func bilerp(_ p: UnsafeBufferPointer<Float>, _ k00: Int, _ k10: Int, _ k01: Int, _ k11: Int,
                       _ a00: Float, _ a10: Float, _ a01: Float, _ a11: Float) -> Float {
        let top: Float = p[k00] * a00 + p[k10] * a10
        let bottom: Float = p[k01] * a01 + p[k11] * a11
        return top + bottom
    }

    /// Separable box blur of an RGB float picture.
    public static func boxBlur(_ img: inout [Float], width w: Int, height h: Int, radius r: Int) {
        guard r > 0, w > 0, h > 0 else { return }
        var tmp = [Float](repeating: 0, count: img.count)
        // Named functions, not one big closure: Swift Playground type-checks a closure's whole
        // body as one expression under a small memory limit.
        func bothPasses(_ src: UnsafeMutableBufferPointer<Float>, _ dst: UnsafeMutableBufferPointer<Float>) {
            blurRows(src, into: dst, width: w, height: h, radius: r)
            blurColumns(dst, into: src, width: w, height: h, radius: r)
        }
        img.withUnsafeMutableBufferPointer { (src: inout UnsafeMutableBufferPointer<Float>) -> Void in
            tmp.withUnsafeMutableBufferPointer { (dst: inout UnsafeMutableBufferPointer<Float>) -> Void in
                bothPasses(src, dst)
            }
        }
    }

    /// The horizontal pass: each row of `src` blurred into `dst`.
    private static func blurRows(_ src: UnsafeMutableBufferPointer<Float>, into dst: UnsafeMutableBufferPointer<Float>,
                                 width w: Int, height h: Int, radius r: Int) {
        let span: Float = Float(2 * r + 1)
        var y: Int = 0
        while y < h {
            var c: Int = 0
            while c < 3 {
                var sum: Float = 0
                var k: Int = -r
                while k <= r {
                    let xx: Int = Swift.min(Swift.max(k, 0), w - 1)
                    sum += src[(y * w + xx) * 3 + c]
                    k += 1
                }
                var x: Int = 0
                while x < w {
                    dst[(y * w + x) * 3 + c] = sum / span
                    let out: Int = Swift.min(Swift.max(x - r, 0), w - 1)
                    let inn: Int = Swift.min(Swift.max(x + r + 1, 0), w - 1)
                    let ai: Int = (y * w + inn) * 3 + c
                    let ao: Int = (y * w + out) * 3 + c
                    let step: Float = src[ai] - src[ao]
                    sum += step
                    x += 1
                }
                c += 1
            }
            y += 1
        }
    }

    /// The vertical pass: each column of `dst` blurred back into `src`.
    private static func blurColumns(_ dst: UnsafeMutableBufferPointer<Float>, into src: UnsafeMutableBufferPointer<Float>,
                                    width w: Int, height h: Int, radius r: Int) {
        let span: Float = Float(2 * r + 1)
        var x: Int = 0
        while x < w {
            var c: Int = 0
            while c < 3 {
                var sum: Float = 0
                var k: Int = -r
                while k <= r {
                    let yy: Int = Swift.min(Swift.max(k, 0), h - 1)
                    sum += dst[(yy * w + x) * 3 + c]
                    k += 1
                }
                var y2: Int = 0
                while y2 < h {
                    src[(y2 * w + x) * 3 + c] = sum / span
                    let out: Int = Swift.min(Swift.max(y2 - r, 0), h - 1)
                    let inn: Int = Swift.min(Swift.max(y2 + r + 1, 0), h - 1)
                    let bi: Int = (inn * w + x) * 3 + c
                    let bo: Int = (out * w + x) * 3 + c
                    let step: Float = dst[bi] - dst[bo]
                    sum += step
                    y2 += 1
                }
                c += 1
            }
            x += 1
        }
    }

    /// The same finish on one of the core's RGBA pictures (used by the tests and previews).
    public static func apply(to image: inout PixelImage, look: Look3D, focusY: Double) {
        let w: Int = image.width
        let h: Int = image.height
        image.rgba.withUnsafeMutableBufferPointer { (buf: inout UnsafeMutableBufferPointer<UInt8>) in
            guard let base = buf.baseAddress else { return }
            apply(base, width: w, height: h, bytesPerRow: w * 4, look: look, focusY: focusY, bgra: false)
        }
    }
}
