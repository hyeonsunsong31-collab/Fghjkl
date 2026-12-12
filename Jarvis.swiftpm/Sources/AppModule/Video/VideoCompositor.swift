import KyoraCore
import Foundation
import UIKit
import CoreGraphics
import CoreVideo

/// Puts each finished frame together in the encoder's pixel buffer: the rendered picture
/// (enlarged crisp for pixel art, smooth otherwise), the sky behind GPU-rendered 3D, the
/// camera finish (bloom, vignette, miniature blur), effects, the fade, and the text.
final class VideoCompositor {
    let width: Int
    let height: Int
    let colorSpace: CGColorSpace = CGColorSpaceCreateDeviceRGB()
    private var fontCache: [String: UIFont] = [:]

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    // MARK: Contexts and images

    /// Runs `body` with a top-left-origin context drawing straight into the pixel buffer.
    @discardableResult
    func draw(into buffer: CVPixelBuffer, _ body: (CGContext) -> Void) -> Bool {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return false }
        let w: Int = CVPixelBufferGetWidth(buffer)
        let h: Int = CVPixelBufferGetHeight(buffer)
        let bytesPerRow: Int = CVPixelBufferGetBytesPerRow(buffer)
        let info: UInt32 = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let ctx = CGContext(data: base, width: w, height: h, bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                                  space: colorSpace, bitmapInfo: info) else { return false }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(ctx)
        body(ctx)
        UIGraphicsPopContext()
        return true
    }

    /// A picture from the core renderers as an image Core Graphics can draw.
    static func cgImage(_ img: PixelImage, opaque: Bool = true) -> CGImage? {
        let data: CFData = Data(img.rgba) as CFData
        guard let provider = CGDataProvider(data: data) else { return nil }
        let alpha: CGImageAlphaInfo = opaque ? .noneSkipLast : .last
        let info = CGBitmapInfo(rawValue: alpha.rawValue)
        return CGImage(width: img.width, height: img.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: img.width * 4,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info, provider: provider, decode: nil,
                       shouldInterpolate: false, intent: .defaultIntent)
    }

    /// A frame (any image) back into the core's picture type, shrunk to `width` for the
    /// quality check.
    static func pixelImage(_ image: CGImage, width w: Int) -> PixelImage? {
        let h: Int = Swift.max(1, Int((Double(image.height) * Double(w) / Double(Swift.max(image.width, 1))).rounded()))
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let ok: Bool = bytes.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) -> Bool in
            let info: UInt32 = CGImageAlphaInfo.premultipliedLast.rawValue
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        // Opaque frames: premultiplied equals straight colour.
        return PixelImage(width: w, height: h, rgba: bytes)
    }

    /// A copy of the pixel buffer as an image (for previews and the quality check), made on
    /// the CPU: no GPU round trip, and the buffer is free for the encoder afterwards.
    func snapshot(_ buffer: CVPixelBuffer) -> CGImage? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let w: Int = CVPixelBufferGetWidth(buffer)
        let h: Int = CVPixelBufferGetHeight(buffer)
        let bytesPerRow: Int = CVPixelBufferGetBytesPerRow(buffer)
        let rowBytes: Int = w * 4
        var copy = Data(count: rowBytes * h)
        copy.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
            guard let out = dst.baseAddress else { return }
            var y: Int = 0
            while y < h {
                memcpy(out + y * rowBytes, base + y * bytesPerRow, rowBytes)
                y += 1
            }
        }
        guard let provider = CGDataProvider(data: copy as CFData) else { return nil }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rowBytes, space: colorSpace,
                       bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// Fills the frame with an image: aspect-fill, crisp (nearest neighbour) or smooth.
    func drawFill(_ image: CGImage, in ctx: CGContext, crisp: Bool) {
        let iw: CGFloat = CGFloat(image.width)
        let ih: CGFloat = CGFloat(image.height)
        let fw: CGFloat = CGFloat(width)
        let fh: CGFloat = CGFloat(height)
        let scale: CGFloat = Swift.max(fw / iw, fh / ih)
        let w: CGFloat = iw * scale
        let h: CGFloat = ih * scale
        ctx.interpolationQuality = crisp ? .none : .high
        UIImage(cgImage: image).draw(in: CGRect(x: (fw - w) / 2, y: (fh - h) / 2, width: w, height: h))
    }

    /// Draws the part `crop` (in image pixels) of a photograph over the whole frame.
    func drawCrop(_ image: CGImage, crop: (x: Double, y: Double, width: Double, height: Double), in ctx: CGContext) {
        let scale: CGFloat = CGFloat(Double(width) / Swift.max(crop.width, 1))
        let rect = CGRect(x: -CGFloat(crop.x) * scale, y: -CGFloat(crop.y) * scale,
                          width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        ctx.interpolationQuality = .high
        UIImage(cgImage: image).draw(in: rect)
    }

    // MARK: Vector frames

    static func cg(_ c: VColor) -> CGColor {
        CGColor(srgbRed: CGFloat(c.r.clamped(0, 1)), green: CGFloat(c.g.clamped(0, 1)), blue: CGFloat(c.b.clamped(0, 1)), alpha: CGFloat(c.a.clamped(0, 1)))
    }

    /// The 2D cartoon style: its drawing operations, anti-aliased by Core Graphics.
    func drawFlat(_ ops: [FlatOp], in ctx: CGContext, scale s: CGFloat) {
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        for op in ops {
            let path = CGMutablePath()
            for contour in op.contours {
                guard let first = contour.first else { continue }
                path.move(to: CGPoint(x: CGFloat(first.x) * s, y: CGFloat(first.y) * s))
                var i: Int = 1
                while i < contour.count {
                    path.addLine(to: CGPoint(x: CGFloat(contour[i].x) * s, y: CGFloat(contour[i].y) * s))
                    i += 1
                }
                if op.kind == .fill || op.closed { path.closeSubpath() }
            }
            switch op.kind {
            case .fill:
                switch op.paint {
                case .solid(let c):
                    ctx.setFillColor(Self.cg(c))
                    ctx.addPath(path)
                    ctx.fillPath(using: .evenOdd)
                case .linear(let a, let b, let p0, let p1):
                    guard let gradient = CGGradient(colorsSpace: colorSpace, colors: [Self.cg(a), Self.cg(b)] as CFArray, locations: [0, 1]) else { continue }
                    ctx.saveGState()
                    ctx.addPath(path)
                    ctx.clip(using: .evenOdd)
                    ctx.drawLinearGradient(gradient, start: CGPoint(x: CGFloat(p0.x) * s, y: CGFloat(p0.y) * s),
                                           end: CGPoint(x: CGFloat(p1.x) * s, y: CGFloat(p1.y) * s),
                                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                    ctx.restoreGState()
                case .radial(let a, let b, let c, let r):
                    guard let gradient = CGGradient(colorsSpace: colorSpace, colors: [Self.cg(a), Self.cg(b)] as CFArray, locations: [0, 1]) else { continue }
                    let centre = CGPoint(x: CGFloat(c.x) * s, y: CGFloat(c.y) * s)
                    ctx.saveGState()
                    ctx.addPath(path)
                    ctx.clip(using: .evenOdd)
                    ctx.drawRadialGradient(gradient, startCenter: centre, startRadius: 0, endCenter: centre, endRadius: CGFloat(r) * s,
                                           options: [.drawsAfterEndLocation])
                    ctx.restoreGState()
                }
            case .stroke:
                guard case .solid(let c) = op.paint else { continue }
                ctx.setStrokeColor(Self.cg(c))
                ctx.setLineWidth(Swift.max(CGFloat(op.width) * s, 0.5))
                ctx.addPath(path)
                ctx.strokePath()
            }
        }
    }

    // MARK: Sky behind the GPU-rendered 3D

    /// The sky of a 3D frame: gradient, sun glow, clouds and light shafts worked out at low
    /// resolution (they are soft), then stars, sun and moon drawn crisp.
    func drawSky(in ctx: CGContext, camera: Camera3D, light: Light3D, look: Look3D, exposure: Float, seed: UInt64) {
        // Small typed steps throughout: the one-piece version was among the slowest code for the
        // compiler to type-check (Swift Playground on the iPad stops at a time limit).
        let lw: Int = 128
        let ratio: Double = Double(height) / Double(width)
        let lh: Int = Swift.max(8, Int((Double(lw) * ratio).rounded()))
        var soft: Light3D = light
        soft.stars = 0
        let raster = SoftRaster3D(width: lw, height: lh, camera: camera, light: soft, look: look)
        raster.clearSky(seed: seed)
        var img = PixelImage(width: lw, height: lh)
        let n: Int = lw * lh
        var i: Int = 0
        while i < n {
            let r: Float = Self.skyTone(raster.rgb[i * 3] * exposure, linear: light.linear)
            let g: Float = Self.skyTone(raster.rgb[i * 3 + 1] * exposure, linear: light.linear)
            let b: Float = Self.skyTone(raster.rgb[i * 3 + 2] * exposure, linear: light.linear)
            let o: Int = i * 4
            img.rgba[o] = Self.skyByte(r)
            img.rgba[o + 1] = Self.skyByte(g)
            img.rgba[o + 2] = Self.skyByte(b)
            img.rgba[o + 3] = 255
            i += 1
        }
        if let sky = Self.cgImage(img) {
            ctx.interpolationQuality = .high
            UIImage(cgImage: sky).draw(in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        if light.stars > 0.01 { drawStars(in: ctx, camera: camera, light: light, seed: seed) }
        let focal: CGFloat = CGFloat(camera.focal(height: height))
        if light.showSun { drawSun(in: ctx, camera: camera, light: light, focal: focal) }
        if light.showMoon && !light.showSun { drawMoon(in: ctx, camera: camera, focal: focal) }
    }

    /// One sky channel to display brightness (filmic curve for linear light, else a shoulder).
    private static func skyTone(_ v: Float, linear: Bool) -> Float {
        if linear {
            let f: Float = SoftRaster3D.filmic(v)
            return powf(f, 1 / 2.2)
        }
        return SoftRaster3D.shoulder(v)
    }

    /// 0…1 to a byte (truncated, as the sky always was).
    private static func skyByte(_ v: Float) -> UInt8 {
        let c: Float = Swift.min(Swift.max(v, 0), 1)
        return UInt8(c * 255)
    }

    /// A filled circle of radius `r` around (x, y).
    private func dot(_ ctx: CGContext, x: CGFloat, y: CGFloat, r: CGFloat) {
        let d: CGFloat = r * 2
        ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: d, height: d))
    }

    /// Stars fixed in the sky, so they stay put while the camera moves.
    private func drawStars(in ctx: CGContext, camera: Camera3D, light: Light3D, seed: UInt64) {
        let unit: CGFloat = CGFloat(height) / 720
        let count: Int = Int(420 * light.stars)
        let starSeed: UInt64 = seed &+ 77
        let w: Float = Float(width)
        let h: Float = Float(height)
        for k in 0..<count {
            let y: Double = VideoRandom.hash(k, 1, starSeed) * 1.05 - 0.05
            let a: Double = VideoRandom.hash(k, 2, starSeed) * Double.pi * 2
            let flat: Double = (1 - y * y).squareRoot()
            let dx: Float = Float(cos(a) * flat)
            let dz: Float = Float(sin(a) * flat)
            let d: SIMD3<Float> = SIMD3<Float>(dx, Float(y), dz)
            let far: SIMD3<Float> = camera.eye + d * 900
            guard let p = camera.project(far, width: width, height: height) else { continue }
            if p.x < 0 || p.y < 0 || p.x >= w || p.y >= h { continue }
            let glow: Double = 0.3 + 0.7 * VideoRandom.hash(k, 3, starSeed)
            let brightness: CGFloat = CGFloat(glow * Double(light.stars))
            let big: Bool = VideoRandom.hash(k, 4, starSeed) > 0.85
            let base: CGFloat = big ? 2.2 : 1.4
            let size: CGFloat = base * unit
            ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 0.95, alpha: Swift.min(brightness, 1)))
            dot(ctx, x: CGFloat(p.x), y: CGFloat(p.y), r: size / 2)
        }
    }

    private func drawSun(in ctx: CGContext, camera: Camera3D, light: Light3D, focal: CGFloat) {
        let far: SIMD3<Float> = camera.eye + light.toSun * 900
        guard let p = camera.project(far, width: width, height: height) else { return }
        let r: CGFloat = focal * 0.034
        let lift: SIMD3<Float> = SIMD3<Float>(repeating: 0.4)
        var sun: SIMD3<Float> = light.sun * 1.6 + lift
        let peak: Float = Swift.max(sun.x, Swift.max(sun.y, sun.z))
        if peak > 1 { sun = sun / peak }
        ctx.setFillColor(CGColor(srgbRed: CGFloat(sun.x), green: CGFloat(sun.y), blue: CGFloat(sun.z), alpha: 1))
        dot(ctx, x: CGFloat(p.x), y: CGFloat(p.y), r: r)
    }

    private func drawMoon(in ctx: CGContext, camera: Camera3D, focal: CGFloat) {
        let m: SIMD3<Float> = SIMD3<Float>(-0.45, 0.42, -0.79)
        let len: Float = (m.x * m.x + m.y * m.y + m.z * m.z).squareRoot()
        let far: SIMD3<Float> = camera.eye + m / len * 900
        guard let p = camera.project(far, width: width, height: height) else { return }
        let r: CGFloat = focal * 0.04
        let x: CGFloat = CGFloat(p.x)
        let y: CGFloat = CGFloat(p.y)
        ctx.setFillColor(CGColor(srgbRed: 0.95, green: 0.95, blue: 0.88, alpha: 1))
        dot(ctx, x: x, y: y, r: r)
        ctx.setFillColor(CGColor(srgbRed: 0.82, green: 0.82, blue: 0.76, alpha: 1))
        let r1: CGFloat = r * 0.21
        let r2: CGFloat = r * 0.15
        dot(ctx, x: x - r * 0.45 + r1, y: y - r * 0.3 + r1, r: r1)
        dot(ctx, x: x + r * 0.15 + r2, y: y + r * 0.2 + r2, r: r2)
    }

    // MARK: Camera finish

    /// Colour grade, vignette, bloom and the miniature blur of the 3D looks, in place, on the
    /// CPU (see `VideoFinish`): a busy or virtual GPU took seconds per frame for the same work.
    func finishLook(_ look: Look3D, buffer: CVPixelBuffer, focusY: Double) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
        let w: Int = CVPixelBufferGetWidth(buffer)
        let h: Int = CVPixelBufferGetHeight(buffer)
        let bytesPerRow: Int = CVPixelBufferGetBytesPerRow(buffer)
        let pixels: UnsafeMutablePointer<UInt8> = base.assumingMemoryBound(to: UInt8.self)
        VideoFinish.apply(pixels, width: w, height: h, bytesPerRow: bytesPerRow, look: look, focusY: focusY, bgra: true)
    }

    // MARK: Effects over GPU-rendered 3D

    /// Sparkles, smoke, splashes and weather from the core's particle list.
    func drawParticles(_ particles: [VideoParticle], camera: Camera3D, in ctx: CGContext) {
        let focal: Float = camera.focal(height: height)
        for p in particles where p.alpha > 0.01 {
            let color: CGColor = Self.cg(p.color)
            if p.screen {
                let x: CGFloat = CGFloat(p.position.x) * CGFloat(width)
                let y: CGFloat = CGFloat(p.position.y) * CGFloat(height)
                let r: CGFloat = Swift.max(CGFloat(p.size) * CGFloat(height) * 0.5, 0.8)
                ctx.setFillColor(color.copy(alpha: CGFloat(p.alpha)) ?? color)
                ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
                continue
            }
            let at = SIMD3<Float>(Float(p.position.x), Float(p.position.y), Float(p.position.z))
            guard let s = camera.project(at, width: width, height: height) else { continue }
            let r: CGFloat = CGFloat(Swift.max(Float(p.size) * 0.6 * focal / s.depth, 0.8))
            if s.x + Float(r) < 0 || s.y + Float(r) < 0 || s.x - Float(r) > Float(width) || s.y - Float(r) > Float(height) { continue }
            let additive: Bool = [.spark, .star, .glow, .flame, .bolt, .streak, .note, .heart].contains(p.shape)
            let inner: CGColor = color.copy(alpha: CGFloat(p.alpha)) ?? color
            let outer: CGColor = color.copy(alpha: 0) ?? color
            guard let gradient = CGGradient(colorsSpace: colorSpace, colors: [inner, outer] as CFArray, locations: [0, 1]) else { continue }
            ctx.saveGState()
            ctx.setBlendMode(additive ? .plusLighter : .normal)
            let centre = CGPoint(x: CGFloat(s.x), y: CGFloat(s.y))
            ctx.drawRadialGradient(gradient, startCenter: centre, startRadius: 0, endCenter: centre, endRadius: r, options: [])
            ctx.restoreGState()
        }
    }

    /// Black or white over the picture for fades and flashes.
    func drawFade(_ amount: Double, white: Bool, in ctx: CGContext) {
        guard amount > 0.001 else { return }
        let v: CGFloat = white ? 1 : 0
        ctx.setFillColor(CGColor(srgbRed: v, green: v, blue: v, alpha: CGFloat(amount.clamped(0, 1))))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    }

    // MARK: Text

    private func font(size: CGFloat, bold: Bool, rounded: Bool) -> UIFont {
        let key: String = "\(Int(size * 10))|\(bold)|\(rounded)"
        if let f = fontCache[key] { return f }
        var f: UIFont = UIFont.systemFont(ofSize: size, weight: bold ? .heavy : .semibold)
        if rounded, let d = f.fontDescriptor.withDesign(.rounded) { f = UIFont(descriptor: d, size: size) }
        fontCache[key] = f
        return f
    }

    /// Titles, captions, subtitles and credits, faded by their own timing.
    func drawOverlays(_ overlays: [(overlay: TextOverlay, opacity: Double)], in ctx: CGContext) {
        for (overlay, opacity) in overlays where opacity > 0.01 {
            let box: VideoAssembly.TextBox = VideoAssembly.layout(overlay.kind, width: width, height: height)
            let lines: [String] = VideoAssembly.wrap(overlay.text, box: box)
            let text: String = lines.joined(separator: "\n")
            let size: CGFloat = CGFloat(box.fontSize)
            let style = NSMutableParagraphStyle()
            style.alignment = box.alignment < 0.25 ? .left : (box.alignment > 0.75 ? .right : .center)
            style.lineBreakMode = .byWordWrapping
            style.lineSpacing = size * 0.12
            let f: UIFont = font(size: size, bold: box.bold, rounded: overlay.kind == .title)
            let alpha: CGFloat = CGFloat(opacity)
            var attributes: [NSAttributedString.Key: Any] = [
                .font: f,
                .foregroundColor: UIColor.white.withAlphaComponent(alpha),
                .paragraphStyle: style,
            ]
            let rect = CGRect(x: box.x, y: box.y, width: box.width, height: box.height)
            let measured: CGRect = (text as NSString).boundingRect(with: CGSize(width: rect.width, height: .greatestFiniteMagnitude),
                                                                    options: [.usesLineFragmentOrigin], attributes: attributes, context: nil)
            // Text sits at the bottom of caption and subtitle boxes, in the middle of the others.
            let bottomAligned: Bool = overlay.kind == .subtitle || overlay.kind == .caption
            let top: CGFloat = bottomAligned ? rect.maxY - measured.height : rect.midY - measured.height / 2
            let textRect = CGRect(x: rect.minX, y: top, width: rect.width, height: measured.height + 2)
            if box.backdrop {
                let padX: CGFloat = size * 0.6
                let padY: CGFloat = size * 0.35
                var bandX: CGFloat = textRect.minX - padX
                let bandW: CGFloat = Swift.min(measured.width, rect.width) + padX * 2
                if style.alignment == .center { bandX = rect.midX - bandW / 2 }
                let band = CGRect(x: bandX, y: textRect.minY - padY, width: bandW, height: measured.height + padY * 2)
                ctx.setFillColor(CGColor(srgbRed: 0, green: 0.03, blue: 0.08, alpha: 0.55 * alpha))
                ctx.addPath(CGPath(roundedRect: band, cornerWidth: size * 0.3, cornerHeight: size * 0.3, transform: nil))
                ctx.fillPath()
            }
            if box.shadow {
                let shadow = NSShadow()
                shadow.shadowColor = UIColor.black.withAlphaComponent(0.6 * alpha)
                shadow.shadowBlurRadius = size * 0.18
                shadow.shadowOffset = CGSize(width: 0, height: size * 0.05)
                attributes[.shadow] = shadow
            }
            if box.outline {
                var stroke: [NSAttributedString.Key: Any] = attributes
                stroke[.foregroundColor] = UIColor.black.withAlphaComponent(0.85 * alpha)
                stroke[.strokeColor] = UIColor.black.withAlphaComponent(0.85 * alpha)
                stroke[.strokeWidth] = 22
                (text as NSString).draw(with: textRect, options: [.usesLineFragmentOrigin], attributes: stroke, context: nil)
            }
            (text as NSString).draw(with: textRect, options: [.usesLineFragmentOrigin], attributes: attributes, context: nil)
        }
    }
}
