import Foundation

/// A point in frame pixels (y down).
public struct FP: Equatable {
    public var x: Double
    public var y: Double
    public init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }
}

/// How a shape is painted.
public enum FlatPaint {
    case solid(VColor)
    /// Linear gradient between two points.
    case linear(VColor, VColor, FP, FP)
    /// Radial gradient from a centre colour to an edge colour.
    case radial(VColor, VColor, FP, Double)
}

/// One vector drawing operation of the flat cartoon style. The app draws these with
/// Core Graphics (anti-aliased, full resolution); tests rasterise them in software.
public struct FlatOp {
    public enum Kind { case fill, stroke }
    public var kind: Kind
    /// Closed contours for fills (even-odd), open or closed polylines for strokes.
    public var contours: [[FP]]
    public var paint: FlatPaint
    public var width: Double = 0
    public var closed: Bool = false

    public init(kind: Kind, contours: [[FP]], paint: FlatPaint, width: Double = 0, closed: Bool = false) {
        self.kind = kind
        self.contours = contours
        self.paint = paint
        self.width = width
        self.closed = closed
    }
}

/// Collects drawing operations for one frame.
public final class FlatCanvas {
    public let width: Double
    public let height: Double
    public private(set) var ops: [FlatOp] = []

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }

    public func fill(_ points: [FP], _ color: VColor) {
        guard points.count >= 3, color.a > 0.002 else { return }
        ops.append(FlatOp(kind: .fill, contours: [points], paint: .solid(color)))
    }

    public func fill(contours: [[FP]], _ paint: FlatPaint) {
        guard !contours.isEmpty else { return }
        ops.append(FlatOp(kind: .fill, contours: contours, paint: paint))
    }

    public func fill(_ points: [FP], _ paint: FlatPaint) {
        guard points.count >= 3 else { return }
        ops.append(FlatOp(kind: .fill, contours: [points], paint: paint))
    }

    public func stroke(_ points: [FP], _ color: VColor, width: Double, closed: Bool = false) {
        guard points.count >= 2, color.a > 0.002, width > 0.05 else { return }
        ops.append(FlatOp(kind: .stroke, contours: [points], paint: .solid(color), width: width, closed: closed))
    }

    public func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ paint: FlatPaint) {
        fill([FP(x, y), FP(x + w, y), FP(x + w, y + h), FP(x, y + h)], paint)
    }

    public func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ color: VColor) {
        rect(x, y, w, h, .solid(color))
    }

    public func circle(_ cx: Double, _ cy: Double, _ r: Double, _ color: VColor) {
        fill(FlatShapes.ellipse(cx, cy, r, r), color)
    }

    public func append(_ op: FlatOp) { ops.append(op) }
}

/// Geometry helpers that return polygons.
public enum FlatShapes {
    public static func segments(_ r: Double) -> Int { Swift.min(Swift.max(Int(abs(r) * 0.7), 12), 64) }

    public static func ellipse(_ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double, rotation: Double = 0, segments n: Int? = nil) -> [FP] {
        let count: Int = n ?? segments(Swift.max(rx, ry))
        var out: [FP] = []
        out.reserveCapacity(count)
        let c: Double = cos(rotation)
        let s: Double = sin(rotation)
        for i in 0..<count {
            let a: Double = Double(i) / Double(count) * 2 * Double.pi
            let x: Double = cos(a) * rx
            let y: Double = sin(a) * ry
            out.append(FP(cx + x * c - y * s, cy + x * s + y * c))
        }
        return out
    }

    public static func roundedRect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double) -> [FP] {
        let rr: Double = Swift.min(r, Swift.min(w, h) / 2)
        if rr < 0.5 { return [FP(x, y), FP(x + w, y), FP(x + w, y + h), FP(x, y + h)] }
        var out: [FP] = []
        let steps: Int = 6
        let corners: [(Double, Double, Double)] = [(x + w - rr, y + rr, -Double.pi / 2), (x + w - rr, y + h - rr, 0),
                                                   (x + rr, y + h - rr, Double.pi / 2), (x + rr, y + rr, Double.pi)]
        for (cx, cy, start) in corners {
            for k in 0...steps {
                let a: Double = start + Double(k) / Double(steps) * Double.pi / 2
                out.append(FP(cx + cos(a) * rr, cy + sin(a) * rr))
            }
        }
        return out
    }

    public static func star(_ cx: Double, _ cy: Double, _ outer: Double, _ inner: Double, points: Int = 5, rotation: Double = 0) -> [FP] {
        var out: [FP] = []
        let n: Int = points * 2
        for i in 0..<n {
            let r: Double = i % 2 == 0 ? outer : inner
            let a: Double = rotation - Double.pi / 2 + Double(i) / Double(n) * 2 * Double.pi
            out.append(FP(cx + cos(a) * r, cy + sin(a) * r))
        }
        return out
    }

    public static func heart(_ cx: Double, _ cy: Double, _ size: Double) -> [FP] {
        var out: [FP] = []
        for i in 0..<32 {
            let t: Double = Double(i) / 32 * 2 * Double.pi
            let x: Double = 16 * pow(sin(t), 3)
            let y: Double = 13 * cos(t) - 5 * cos(2 * t) - 2 * cos(3 * t) - cos(4 * t)
            out.append(FP(cx + x / 17 * size, cy - y / 17 * size))
        }
        return out
    }

    /// A stadium shape between two points.
    public static func capsule(_ a: FP, _ b: FP, _ r: Double) -> [FP] {
        let dx: Double = b.x - a.x
        let dy: Double = b.y - a.y
        let angle: Double = atan2(dy, dx)
        var out: [FP] = []
        let steps: Int = Swift.max(6, Swift.min(Int(r), 14))
        for k in 0...steps {
            let t: Double = angle - Double.pi / 2 + Double(k) / Double(steps) * Double.pi
            out.append(FP(b.x + cos(t) * r, b.y + sin(t) * r))
        }
        for k in 0...steps {
            let t: Double = angle + Double.pi / 2 + Double(k) / Double(steps) * Double.pi
            out.append(FP(a.x + cos(t) * r, a.y + sin(t) * r))
        }
        return out
    }

    /// A tapered band along a polyline (tails, seaweed, ribbons): width from `w0` to `w1`.
    public static func ribbon(_ pts: [FP], _ w0: Double, _ w1: Double) -> [FP] {
        guard pts.count >= 2 else { return [] }
        var left: [FP] = []
        var right: [FP] = []
        let n: Int = pts.count
        for i in 0..<n {
            let prev: FP = pts[Swift.max(i - 1, 0)]
            let next: FP = pts[Swift.min(i + 1, n - 1)]
            var dx: Double = next.x - prev.x
            var dy: Double = next.y - prev.y
            let len: Double = Swift.max((dx * dx + dy * dy).squareRoot(), 1e-6)
            dx /= len
            dy /= len
            let t: Double = Double(i) / Double(n - 1)
            let w: Double = (w0 + (w1 - w0) * t) / 2
            left.append(FP(pts[i].x - dy * w, pts[i].y + dx * w))
            right.append(FP(pts[i].x + dy * w, pts[i].y - dx * w))
        }
        return left + right.reversed()
    }

    /// A ring between two radii, as two contours (fill even-odd).
    public static func ring(_ cx: Double, _ cy: Double, _ r0: Double, _ r1: Double) -> [[FP]] {
        [ellipse(cx, cy, r1, r1), ellipse(cx, cy, r0, r0)]
    }
}

/// Software rasteriser for flat operations (supersampled, for previews and tests).
public enum FlatRaster {
    public static func render(_ ops: [FlatOp], width: Int, height: Int, supersample k: Int = 3, background: VColor = .black) -> PixelImage {
        let s: Double = Double(k)
        var big = PixelImage(width: width * k, height: height * k, fill: background)
        for op in ops {
            switch op.kind {
            case .fill:
                let scaled: [[FP]] = op.contours.map { c in c.map { FP($0.x * s, $0.y * s) } }
                fill(&big, contours: scaled, paint: scaledPaint(op.paint, s))
            case .stroke:
                guard case .solid(let color) = op.paint else { continue }
                for contour in op.contours {
                    var pts: [FP] = contour.map { FP($0.x * s, $0.y * s) }
                    if op.closed, let first = pts.first { pts.append(first) }
                    strokePolyline(&big, pts, width: op.width * s, color: color)
                }
            }
        }
        return downsample(big, k)
    }

    private static func scaledPaint(_ p: FlatPaint, _ s: Double) -> FlatPaint {
        switch p {
        case .solid: return p
        case .linear(let a, let b, let p0, let p1): return .linear(a, b, FP(p0.x * s, p0.y * s), FP(p1.x * s, p1.y * s))
        case .radial(let a, let b, let c, let r): return .radial(a, b, FP(c.x * s, c.y * s), r * s)
        }
    }

    /// Even-odd scanline fill of several contours.
    public static func fill(_ img: inout PixelImage, contours: [[FP]], paint: FlatPaint) {
        var minY: Double = .greatestFiniteMagnitude
        var maxY: Double = -.greatestFiniteMagnitude
        for c in contours {
            for p in c {
                minY = Swift.min(minY, p.y)
                maxY = Swift.max(maxY, p.y)
            }
        }
        guard minY < maxY else { return }
        let y0: Int = Swift.max(Int(minY.rounded(.down)), 0)
        let y1: Int = Swift.min(Int(maxY.rounded(.up)), img.height - 1)
        guard y1 >= y0 else { return }
        var xs: [Double] = []
        for y in y0...y1 {
            let sy: Double = Double(y) + 0.5
            xs.removeAll(keepingCapacity: true)
            for c in contours where c.count >= 3 {
                var j: Int = c.count - 1
                for i in 0..<c.count {
                    let a: FP = c[i]
                    let b: FP = c[j]
                    if (a.y > sy) != (b.y > sy) {
                        xs.append(a.x + (sy - a.y) / (b.y - a.y) * (b.x - a.x))
                    }
                    j = i
                }
            }
            if xs.count < 2 { continue }
            xs.sort()
            var k = 0
            while k + 1 < xs.count {
                let xa: Int = Swift.max(Int((xs[k] - 0.5).rounded(.up)), 0)
                let xb: Int = Swift.min(Int((xs[k + 1] - 0.5).rounded(.down)), img.width - 1)
                if xb >= xa {
                    for x in xa...xb { img.plot(x, y, color(paint, Double(x) + 0.5, sy).bytes) }
                }
                k += 2
            }
        }
    }

    @inline(__always)
    public static func color(_ paint: FlatPaint, _ x: Double, _ y: Double) -> VColor {
        switch paint {
        case .solid(let c): return c
        case .linear(let a, let b, let p0, let p1):
            let dx: Double = p1.x - p0.x
            let dy: Double = p1.y - p0.y
            let len2: Double = Swift.max(dx * dx + dy * dy, 1e-9)
            let t: Double = ((x - p0.x) * dx + (y - p0.y) * dy) / len2
            return a.mixed(b, t.clamped(0, 1))
        case .radial(let a, let b, let c, let r):
            let dx: Double = x - c.x
            let dy: Double = y - c.y
            let t: Double = ((dx * dx + dy * dy).squareRoot() / Swift.max(r, 1e-6)).clamped(0, 1)
            return a.mixed(b, t)
        }
    }

    /// Round-jointed stroke: a quad per segment and a disc per joint.
    public static func strokePolyline(_ img: inout PixelImage, _ pts: [FP], width: Double, color: VColor) {
        let r: Double = Swift.max(width / 2, 0.5)
        // Opaque strokes are drawn as unions; translucent ones are drawn once per piece (slight overlap is fine for previews).
        for i in 0..<pts.count {
            img.fillDisc(pts[i].x, pts[i].y, r, color)
            if i + 1 < pts.count {
                let a: FP = pts[i]
                let b: FP = pts[i + 1]
                let dx: Double = b.x - a.x
                let dy: Double = b.y - a.y
                let len: Double = Swift.max((dx * dx + dy * dy).squareRoot(), 1e-6)
                let nx: Double = -dy / len * r
                let ny: Double = dx / len * r
                fill(&img, contours: [[FP(a.x + nx, a.y + ny), FP(b.x + nx, b.y + ny), FP(b.x - nx, b.y - ny), FP(a.x - nx, a.y - ny)]],
                     paint: .solid(color))
            }
        }
    }

    /// Box-filter reduction (the anti-aliasing of the supersampled picture).
    public static func downsample(_ big: PixelImage, _ k: Int) -> PixelImage {
        if k <= 1 { return big }
        let w: Int = big.width / k
        let h: Int = big.height / k
        var out = PixelImage(width: w, height: h)
        let n: Int = k * k
        func downsampleRows(_ src: UnsafeBufferPointer<UInt8>, _ dst: inout UnsafeMutableBufferPointer<UInt8>) {
            for y in 0..<h {
                for x in 0..<w {
                    var r = 0, g = 0, b = 0, a = 0
                    for sy in 0..<k {
                        var i: Int = ((y * k + sy) * big.width + x * k) * 4
                        for _ in 0..<k {
                            r += Int(src[i]); g += Int(src[i + 1]); b += Int(src[i + 2]); a += Int(src[i + 3])
                            i += 4
                        }
                    }
                    let o: Int = (y * w + x) * 4
                    dst[o] = UInt8(r / n)
                    dst[o + 1] = UInt8(g / n)
                    dst[o + 2] = UInt8(b / n)
                    dst[o + 3] = UInt8(a / n)
                }
            }
        }
        big.rgba.withUnsafeBufferPointer { (src: UnsafeBufferPointer<UInt8>) -> Void in out.rgba.withUnsafeMutableBufferPointer { (dst: inout UnsafeMutableBufferPointer<UInt8>) -> Void in downsampleRows(src, &dst) } }
        return out
    }
}
