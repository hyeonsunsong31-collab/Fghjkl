import Foundation

/// An RGBA picture (row-major from the top, 4 bytes a pixel, straight alpha).
public struct PixelImage: Equatable {
    public var width: Int
    public var height: Int
    public var rgba: [UInt8]

    public init(width: Int, height: Int, fill: VColor = .clear) {
        self.width = Swift.max(width, 1)
        self.height = Swift.max(height, 1)
        rgba = [UInt8](repeating: 0, count: self.width * self.height * 4)
        if fill.a > 0 { self.fill(fill) }
    }

    public init(width: Int, height: Int, rgba: [UInt8]) {
        self.width = width
        self.height = height
        self.rgba = rgba
    }

    public func pixel(_ x: Int, _ y: Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        let i: Int = (y * width + x) * 4
        return (rgba[i], rgba[i + 1], rgba[i + 2], rgba[i + 3])
    }

    public func color(_ x: Int, _ y: Int) -> VColor {
        let p = pixel(x, y)
        return VColor(Double(p.r) / 255, Double(p.g) / 255, Double(p.b) / 255, Double(p.a) / 255)
    }

    // MARK: Drawing (alpha-blended, clipped)

    public mutating func fill(_ c: VColor) {
        let b = c.bytes
        rgba.withUnsafeMutableBufferPointer { (buf: inout UnsafeMutableBufferPointer<UInt8>) in
            var i = 0
            let n: Int = buf.count
            while i < n {
                buf[i] = b.0
                buf[i + 1] = b.1
                buf[i + 2] = b.2
                buf[i + 3] = b.3
                i += 4
            }
        }
    }

    /// Blends one pixel (no bounds check beyond a guard).
    @inline(__always)
    public mutating func plot(_ x: Int, _ y: Int, _ c: (UInt8, UInt8, UInt8, UInt8)) {
        guard x >= 0, y >= 0, x < width, y < height, c.3 > 0 else { return }
        let i: Int = (y * width + x) * 4
        if c.3 == 255 {
            rgba[i] = c.0
            rgba[i + 1] = c.1
            rgba[i + 2] = c.2
            rgba[i + 3] = 255
            return
        }
        let a: Int = Int(c.3)
        let ia: Int = 255 - a
        rgba[i] = rasterBlend(Int(c.0), Int(rgba[i]), a, ia)
        rgba[i + 1] = rasterBlend(Int(c.1), Int(rgba[i + 1]), a, ia)
        rgba[i + 2] = rasterBlend(Int(c.2), Int(rgba[i + 2]), a, ia)
        let da: Int = Int(rgba[i + 3])
        rgba[i + 3] = rasterAlpha(a, da, ia)
    }

    public mutating func plot(_ x: Int, _ y: Int, _ c: VColor) { plot(x, y, c.bytes) }

    public mutating func fillRect(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ c: VColor) {
        let x0: Int = Swift.max(x, 0)
        let y0: Int = Swift.max(y, 0)
        let x1: Int = Swift.min(x + w, width)
        let y1: Int = Swift.min(y + h, height)
        guard x1 > x0, y1 > y0 else { return }
        let b = c.bytes
        guard b.3 > 0 else { return }
        let stride: Int = width
        // A function, not one big closure (Swift Playground's type-checker memory limit).
        rgba.withUnsafeMutableBufferPointer { (buf: inout UnsafeMutableBufferPointer<UInt8>) -> Void in
            Self.fillRows(buf, x0: x0, x1: x1, y0: y0, y1: y1, stride: stride, colour: b)
        }
    }

    private static func fillRows(_ buf: UnsafeMutableBufferPointer<UInt8>, x0: Int, x1: Int, y0: Int, y1: Int,
                                 stride: Int, colour b: (UInt8, UInt8, UInt8, UInt8)) {
        let opaque: Bool = b.3 == 255
        let a: Int = Int(b.3)
        let ia: Int = 255 - a
        for yy in y0..<y1 {
            var i: Int = (yy * stride + x0) * 4
            for _ in x0..<x1 {
                if opaque {
                    buf[i] = b.0
                    buf[i + 1] = b.1
                    buf[i + 2] = b.2
                    buf[i + 3] = 255
                } else {
                    buf[i] = rasterBlend(Int(b.0), Int(buf[i]), a, ia)
                    buf[i + 1] = rasterBlend(Int(b.1), Int(buf[i + 1]), a, ia)
                    buf[i + 2] = rasterBlend(Int(b.2), Int(buf[i + 2]), a, ia)
                    buf[i + 3] = rasterAlpha(a, Int(buf[i + 3]), ia)
                }
                i += 4
            }
        }
    }

    /// A filled circle (or ellipse with `ry`).
    public mutating func fillDisc(_ cx: Double, _ cy: Double, _ r: Double, _ c: VColor, ry: Double? = nil) {
        let rx: Double = Swift.max(r, 0.5)
        let rr: Double = Swift.max(ry ?? r, 0.5)
        let y0: Int = Swift.max(Int((cy - rr).rounded(.down)), 0)
        let y1: Int = Swift.min(Int((cy + rr).rounded(.up)), height - 1)
        guard y1 >= y0 else { return }
        let b = c.bytes
        for y in y0...y1 {
            let dy: Double = (Double(y) + 0.5 - cy) / rr
            let k: Double = 1 - dy * dy
            if k < 0 { continue }
            let half: Double = rx * k.squareRoot()
            let xa: Int = Int((cx - half).rounded())
            let xb: Int = Int((cx + half).rounded())
            let lo: Int = Swift.max(xa, 0)
            let hi: Int = Swift.min(xb, width)
            if hi <= lo { continue }
            for x in lo..<hi { plot(x, y, b) }
        }
    }

    /// A one-pixel line (Bresenham).
    public mutating func line(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int, _ c: VColor) {
        let b = c.bytes
        var x: Int = x0
        var y: Int = y0
        let dx: Int = abs(x1 - x0)
        let dy: Int = -abs(y1 - y0)
        let sx: Int = x0 < x1 ? 1 : -1
        let sy: Int = y0 < y1 ? 1 : -1
        var err: Int = dx + dy
        var guardCount = 0
        while guardCount < 8192 {
            plot(x, y, b)
            if x == x1 && y == y1 { break }
            let e2: Int = 2 * err
            if e2 >= dy { err += dy; x += sx }
            if e2 <= dx { err += dx; y += sy }
            guardCount += 1
        }
    }

    /// A filled convex or concave polygon (even-odd scanline fill, pixel centres).
    public mutating func fillPolygon(_ points: [(Double, Double)], _ c: VColor) {
        guard points.count >= 3 else { return }
        var minY: Double = points[0].1
        var maxY: Double = points[0].1
        for p in points {
            minY = Swift.min(minY, p.1)
            maxY = Swift.max(maxY, p.1)
        }
        let y0: Int = Swift.max(Int(minY.rounded(.down)), 0)
        let y1: Int = Swift.min(Int(maxY.rounded(.up)), height - 1)
        guard y1 >= y0 else { return }
        let b = c.bytes
        var xs: [Double] = []
        for y in y0...y1 {
            let sy: Double = Double(y) + 0.5
            xs.removeAll(keepingCapacity: true)
            var j: Int = points.count - 1
            for i in 0..<points.count {
                let a = points[i]
                let p = points[j]
                if (a.1 > sy) != (p.1 > sy) {
                    let x: Double = a.0 + (sy - a.1) / (p.1 - a.1) * (p.0 - a.0)
                    xs.append(x)
                }
                j = i
            }
            if xs.count < 2 { continue }
            xs.sort()
            var k = 0
            while k + 1 < xs.count {
                let xa: Int = Swift.max(Int((xs[k] - 0.5).rounded(.up)), 0)
                let xb: Int = Swift.min(Int((xs[k + 1] - 0.5).rounded(.down)), width - 1)
                if xb >= xa { for x in xa...xb { plot(x, y, b) } }
                k += 2
            }
        }
    }

    /// Draws `src` with its top-left at (x, y), each source pixel as a `scale`×`scale` block.
    public mutating func blit(_ src: PixelImage, x: Int, y: Int, scale: Int = 1, opacity: Double = 1,
                       tint: VColor? = nil, tintAmount: Double = 0) {
        let s: Int = Swift.max(scale, 1)
        let op: Int = Int((opacity.clamped(0, 1) * 255).rounded())
        guard op > 0 else { return }
        let tb = tint?.bytes
        let tk: Int = Int((tintAmount.clamped(0, 1) * 255).rounded())
        let dstW: Int = width
        let dstH: Int = height
        let sw: Int = src.width
        let sh: Int = src.height
        // Visible range in source pixels.
        let sx0: Int = Swift.max(0, (-x + s - 1) / s)
        let sy0: Int = Swift.max(0, (-y + s - 1) / s)
        let sx1: Int = Swift.min(sw, (dstW - x + s - 1) / s)
        let sy1: Int = Swift.min(sh, (dstH - y + s - 1) / s)
        guard sx1 > sx0, sy1 > sy0 else { return }
        func blitRows(_ sp: UnsafeBufferPointer<UInt8>, _ dp: inout UnsafeMutableBufferPointer<UInt8>) {
            for sy in sy0..<sy1 {
                for sx in sx0..<sx1 {
                    let si: Int = (sy * sw + sx) * 4
                    var a: Int = Int(sp[si + 3])
                    if a == 0 { continue }
                    a = a * op / 255
                    var r: Int = Int(sp[si])
                    var g: Int = Int(sp[si + 1])
                    var b: Int = Int(sp[si + 2])
                    if let t = tb, tk > 0 {
                        r = (r * (255 - tk) + Int(t.0) * tk) / 255
                        g = (g * (255 - tk) + Int(t.1) * tk) / 255
                        b = (b * (255 - tk) + Int(t.2) * tk) / 255
                    }
                    let ia: Int = 255 - a
                    for oy in 0..<s {
                        let dy: Int = y + sy * s + oy
                        if dy < 0 || dy >= dstH { continue }
                        for ox in 0..<s {
                            let dx: Int = x + sx * s + ox
                            if dx < 0 || dx >= dstW { continue }
                            let di: Int = (dy * dstW + dx) * 4
                            if a == 255 {
                                dp[di] = UInt8(r)
                                dp[di + 1] = UInt8(g)
                                dp[di + 2] = UInt8(b)
                                dp[di + 3] = 255
                            } else {
                                dp[di] = rasterBlend(r, Int(dp[di]), a, ia)
                                dp[di + 1] = rasterBlend(g, Int(dp[di + 1]), a, ia)
                                dp[di + 2] = rasterBlend(b, Int(dp[di + 2]), a, ia)
                                dp[di + 3] = rasterAlpha(a, Int(dp[di + 3]), ia)
                            }
                        }
                    }
                }
            }
        }
        src.rgba.withUnsafeBufferPointer { (sp: UnsafeBufferPointer<UInt8>) -> Void in rgba.withUnsafeMutableBufferPointer { (dp: inout UnsafeMutableBufferPointer<UInt8>) -> Void in blitRows(sp, &dp) } }
    }

    /// Nearest-neighbour enlargement (crisp pixel art).
    public func scaled(by factor: Int) -> PixelImage {
        let f: Int = Swift.max(factor, 1)
        if f == 1 { return self }
        var out = PixelImage(width: width * f, height: height * f)
        out.blit(self, x: 0, y: 0, scale: f)
        return out
    }

    /// Bilinear resize (thumbnails, previews).
    public func resized(width w: Int, height h: Int) -> PixelImage {
        var out = PixelImage(width: w, height: h)
        let sx: Double = Double(width) / Double(w)
        let sy: Double = Double(height) / Double(h)
        for y in 0..<h {
            let fy: Double = Swift.max(0, (Double(y) + 0.5) * sy - 0.5)
            let y0: Int = Swift.min(Int(fy), height - 1)
            let y1: Int = Swift.min(y0 + 1, height - 1)
            let ty: Double = fy - Double(y0)
            for x in 0..<w {
                let fx: Double = Swift.max(0, (Double(x) + 0.5) * sx - 0.5)
                let x0: Int = Swift.min(Int(fx), width - 1)
                let x1: Int = Swift.min(x0 + 1, width - 1)
                let tx: Double = fx - Double(x0)
                for ch in 0..<4 {
                    let a: Double = Double(rgba[(y0 * width + x0) * 4 + ch])
                    let b: Double = Double(rgba[(y0 * width + x1) * 4 + ch])
                    let c: Double = Double(rgba[(y1 * width + x0) * 4 + ch])
                    let d: Double = Double(rgba[(y1 * width + x1) * 4 + ch])
                    let top: Double = a + (b - a) * tx
                    let bottom: Double = c + (d - c) * tx
                    out.rgba[(y * w + x) * 4 + ch] = UInt8((top + (bottom - top) * ty).rounded().clamped(0, 255))
                }
            }
        }
        return out
    }

    /// Mixes every pixel toward a colour (fades, flashes, night tint).
    public mutating func wash(_ c: VColor, _ amount: Double) {
        let k: Int = Int((amount.clamped(0, 1) * 256).rounded())
        guard k > 0 else { return }
        let b = c.bytes
        let r: Int = Int(b.0) * k
        let g: Int = Int(b.1) * k
        let bl: Int = Int(b.2) * k
        let ik: Int = 256 - k
        func washRows(_ buf: inout UnsafeMutableBufferPointer<UInt8>) {
            var i = 0
            let n: Int = buf.count
            while i < n {
                buf[i] = UInt8((Int(buf[i]) * ik + r) >> 8)
                buf[i + 1] = UInt8((Int(buf[i + 1]) * ik + g) >> 8)
                buf[i + 2] = UInt8((Int(buf[i + 2]) * ik + bl) >> 8)
                i += 4
            }
        }
        rgba.withUnsafeMutableBufferPointer { (buf: inout UnsafeMutableBufferPointer<UInt8>) -> Void in washRows(&buf) }
    }

    /// Makes every pixel opaque over `background` (for encoding).
    public mutating func flatten(on background: VColor) {
        let b = background.bytes
        rgba.withUnsafeMutableBufferPointer { (buf: inout UnsafeMutableBufferPointer<UInt8>) in
            var i = 0
            let n: Int = buf.count
            while i < n {
                let a: Int = Int(buf[i + 3])
                if a < 255 {
                    let ia: Int = 255 - a
                    buf[i] = rasterBlend(Int(buf[i]), Int(b.0), a, ia)
                    buf[i + 1] = rasterBlend(Int(buf[i + 1]), Int(b.1), a, ia)
                    buf[i + 2] = rasterBlend(Int(buf[i + 2]), Int(b.2), a, ia)
                    buf[i + 3] = 255
                }
                i += 4
            }
        }
    }

    // MARK: PNG

    /// The picture as a PNG file (8-bit RGBA).
    public func png() -> [UInt8] {
        var raw: [UInt8] = []
        raw.reserveCapacity((width * 4 + 1) * height)
        for y in 0..<height {
            raw.append(0)
            let start: Int = y * width * 4
            raw.append(contentsOf: rgba[start..<(start + width * 4)])
        }
        var zlib: [UInt8] = [0x78, 0x9C]
        zlib.append(contentsOf: Deflate.compress(raw))
        let adler: UInt32 = Adler32.checksum(raw)
        zlib.append(contentsOf: PixelImage.bigEndian(adler))

        var out: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        var header: [UInt8] = PixelImage.bigEndian(UInt32(width)) + PixelImage.bigEndian(UInt32(height))
        header.append(contentsOf: [8, 6, 0, 0, 0])
        PixelImage.chunk("IHDR", header, into: &out)
        PixelImage.chunk("IDAT", zlib, into: &out)
        PixelImage.chunk("IEND", [], into: &out)
        return out
    }

    private static func bigEndian(_ v: UInt32) -> [UInt8] {
        [UInt8(v >> 24 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)]
    }

    private static func chunk(_ type: String, _ data: [UInt8], into out: inout [UInt8]) {
        out.append(contentsOf: bigEndian(UInt32(data.count)))
        let typeBytes: [UInt8] = Array(type.utf8)
        out.append(contentsOf: typeBytes)
        out.append(contentsOf: data)
        out.append(contentsOf: bigEndian(CRC32.checksum(typeBytes + data)))
    }

    // MARK: Checks

    /// Number of distinct opaque colours (a pixel-art check).
    public var colorCount: Int {
        var seen = Set<UInt32>()
        var i = 0
        while i < rgba.count {
            if rgba[i + 3] > 0 {
                let r: UInt32 = UInt32(rgba[i]) << 16
                let g: UInt32 = UInt32(rgba[i + 1]) << 8
                let b: UInt32 = UInt32(rgba[i + 2])
                let key: UInt32 = r | g | b
                seen.insert(key)
            }
            i += 4
        }
        return seen.count
    }

    /// Share of pixels that are at least partly opaque.
    public var coverage: Double {
        var n = 0
        var i = 3
        while i < rgba.count {
            if rgba[i] > 0 { n += 1 }
            i += 4
        }
        return Double(n) / Double(Swift.max(width * height, 1))
    }
}

/// Ordered (Bayer) dithering for retro gradients.
public enum Dither {
    public static let bayer4: [Double] = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5].map { ($0 + 0.5) / 16 }

    /// Threshold in 0…1 for a pixel.
    @inline(__always)
    public static func threshold(_ x: Int, _ y: Int) -> Double { bayer4[(y & 3) * 4 + (x & 3)] }

    /// A colour from a gradient quantised to `steps` bands and dithered between them.
    public static func band(_ a: VColor, _ b: VColor, _ t: Double, steps: Int, x: Int, y: Int) -> VColor {
        let s: Double = Double(Swift.max(steps, 2) - 1)
        let v: Double = t.clamped(0, 1) * s
        let lo: Double = v.rounded(.down)
        let frac: Double = v - lo
        let pick: Double = frac > threshold(x, y) ? lo + 1 : lo
        return a.mixed(b, pick / s)
    }
}

// Small typed helpers: the same arithmetic written inline took the compiler a quarter of a
// second per line to type-check.
@inline(__always)
public func rasterBlend(_ source: Int, _ destination: Int, _ a: Int, _ ia: Int) -> UInt8 {
    let v: Int = (source * a + destination * ia) / 255
    return UInt8(clamping: v)
}

@inline(__always)
public func rasterAlpha(_ a: Int, _ destination: Int, _ ia: Int) -> UInt8 {
    let v: Int = a + destination * ia / 255
    return UInt8(clamping: Swift.min(255, v))
}

/// 0…1 to a byte, rounded (one typed step: the inline form was slow to type-check).
@inline(__always)
public func unitByte(_ v: Float) -> UInt8 {
    let c: Float = Swift.min(Swift.max(v, 0), 1)
    return UInt8(c * 255 + 0.5)
}

@inline(__always)
public func unitByte(_ v: Double) -> UInt8 {
    let c: Double = Swift.min(Swift.max(v, 0), 1)
    return UInt8(c * 255 + 0.5)
}

