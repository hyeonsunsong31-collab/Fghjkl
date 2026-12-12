import Foundation

/// How a surface takes the light.
public enum Finish3D: Int {
    case matte, plastic, metal, glass, emissive, water, ground, stone, wood

    public static func from(material: String) -> Finish3D {
        switch material {
        case "metal", "chrome", "gold", "steel", "silver": return .metal
        case "glass", "crystal", "ice": return .glass
        case "emissive", "neon", "glow", "light": return .emissive
        case "stone", "concrete", "marble", "brick": return .stone
        case "wood": return .wood
        case "fabric", "cloth", "rubber", "matte", "paper": return .matte
        default: return .plastic
        }
    }
}

/// One mesh to draw.
public struct Draw3D {
    public var mesh: MeshData
    public var transform: RigMatrix
    public var color: SIMD3<Float>
    /// Colour per vertex (terrain); overrides `color`.
    public var vertexColors: [SIMD3<Float>]?
    public var finish: Finish3D
    /// Outline group: pixels of different groups get an ink line between them (0 = none).
    public var group: Int32

    public init(mesh: MeshData, transform: RigMatrix, color: SIMD3<Float>, vertexColors: [SIMD3<Float>]? = nil, finish: Finish3D, group: Int32) {
        self.mesh = mesh
        self.transform = transform
        self.color = color
        self.vertexColors = vertexColors
        self.finish = finish
        self.group = group
    }
}

/// A pinhole camera looking from `eye` at `target` (y up).
public struct Camera3D {
    public var eye: SIMD3<Float>
    public var target: SIMD3<Float>
    /// Vertical field of view in degrees.
    public var fovY: Float
    public var near: Float = 0.08

    public struct Basis {
        public var right: SIMD3<Float>
        public var up: SIMD3<Float>
        public var forward: SIMD3<Float>

        public init(right: SIMD3<Float>, up: SIMD3<Float>, forward: SIMD3<Float>) {
            self.right = right
            self.up = up
            self.forward = forward
        }
    }

    public var basis: Basis {
        var f: SIMD3<Float> = target - eye
        let fl: Float = (f.x * f.x + f.y * f.y + f.z * f.z).squareRoot()
        f = fl > 1e-6 ? f / fl : SIMD3(0, 0, -1)
        var r: SIMD3<Float> = RigMatrix.cross(f, SIMD3(0, 1, 0))
        let rl: Float = (r.x * r.x + r.y * r.y + r.z * r.z).squareRoot()
        r = rl > 1e-5 ? r / rl : SIMD3(1, 0, 0)
        let u: SIMD3<Float> = RigMatrix.cross(r, f)
        return Basis(right: r, up: u, forward: f)
    }

    /// Focal length in pixels for an image `height` pixels tall.
    public func focal(height: Int) -> Float {
        Float(height) * 0.5 / tanf(fovY * Float.pi / 360)
    }

    /// Screen position (pixels, y down) and depth of a world point; nil behind the camera.
    public func project(_ p: SIMD3<Float>, width: Int, height: Int) -> (x: Float, y: Float, depth: Float)? {
        let b: Basis = basis
        let v: SIMD3<Float> = p - eye
        let z: Float = v.x * b.forward.x + v.y * b.forward.y + v.z * b.forward.z
        guard z > near else { return nil }
        let x: Float = v.x * b.right.x + v.y * b.right.y + v.z * b.right.z
        let y: Float = v.x * b.up.x + v.y * b.up.y + v.z * b.up.z
        let f: Float = focal(height: height)
        return (Float(width) * 0.5 + x / z * f, Float(height) * 0.5 - y / z * f, z)
    }

    public init(eye: SIMD3<Float>, target: SIMD3<Float>, fovY: Float, near: Float = 0.08) {
        self.eye = eye
        self.target = target
        self.fovY = fovY
        self.near = near
    }
}

/// The light of a scene in renderer terms.
public struct Light3D {
    public var toSun: SIMD3<Float>
    public var sun: SIMD3<Float>
    public var skyAmbient: SIMD3<Float>
    public var groundAmbient: SIMD3<Float>
    public var fog: SIMD3<Float>
    /// Fog per metre.
    public var fogDensity: Float
    public var skyTop: SIMD3<Float>
    public var skyHorizon: SIMD3<Float>
    public var water: SIMD3<Float>
    public var stars: Float
    public var clouds: Float
    public var showSun: Bool
    public var showMoon: Bool
    public var underwater: Bool
    public var exposure: Float
    /// Colours are linear light (the realistic and HD-2D looks).
    public var linear: Bool
    /// Automatic exposure: the frame's metered brightness is brought towards `key`, with
    /// the correction kept between `minExposure` and `maxExposure` (a night scene is lifted
    /// until it reads as moonlight, not black; a sunny beach is held back from burning out).
    public var key: Float = 0.24
    public var minExposure: Float = 0.45
    public var maxExposure: Float = 1.8
    /// Open space: stars all around, no horizon haze below.
    public var space: Bool = false

    public static func toLinear(_ c: VColor, _ linear: Bool) -> SIMD3<Float> {
        let v = SIMD3<Float>(Float(c.r), Float(c.g), Float(c.b))
        if !linear { return v }
        return SIMD3<Float>(powf(v.x, 2.2), powf(v.y, 2.2), powf(v.z, 2.2))
    }

    public static func from(_ look: EnvironmentLook, night: Bool, linear: Bool) -> Light3D {
        let el: Float = Float(Swift.max(look.sunElevation, 2)) * Float.pi / 180
        let az: Float = Float(look.sunAzimuth) * Float.pi / 180
        // Azimuth 0 puts the sun behind the camera's right shoulder (towards +z, +x).
        let toSun = SIMD3<Float>(sinf(az) * cosf(el), sinf(el), cosf(az) * cosf(el))
        // The look already holds the time of day (a night look has a dim blue moon and
        // little sky light), so the intensities are used as they are.
        let interior: Bool = look.interior
        // Underground the light is torchlight: warm, from the side, a little stronger than
        // the flat colours suggest.
        let sunK: Float = Float(look.sunIntensity) * (interior ? 3.4 : 1)
        let ambK: Float = Float(look.ambientIntensity) * (interior ? 1.5 : 1)
        let sun: SIMD3<Float> = toLinear(look.sunColor, linear) * sunK * (linear ? 2.6 : 0.95)
        let sky: SIMD3<Float> = toLinear(look.ambient, linear) * ambK * (linear ? 1.25 : 0.95)
        let groundC: SIMD3<Float> = toLinear(look.ground.mixed(look.ambient, 0.5), linear) * ambK * (linear ? 0.7 : 0.6)
        // Fog: the look's 0…1 density spread over a scene-sized distance.
        let density: Float = Float(look.fogDensity) * (look.underwater ? 0.09 : 0.012)
        var light = Light3D(toSun: toSun, sun: sun, skyAmbient: sky, groundAmbient: groundC, fog: toLinear(look.fog, linear), fogDensity: density,
                            skyTop: toLinear(look.skyTop, linear), skyHorizon: toLinear(look.skyHorizon, linear), water: toLinear(look.water, linear),
                            stars: Float(look.stars), clouds: Float(look.clouds),
                            showSun: !night && !look.underwater && !interior && look.sunElevation > 0,
                            showMoon: (look.showMoon || night) && !interior, underwater: look.underwater, exposure: Float(look.exposure), linear: linear)
        light.space = look.space
        // Metering targets: the toon look meters display values, the linear looks meter light.
        if look.space {
            // Black sky with sunlit things in it: never lift the darkness.
            light.key = linear ? 0.07 : 0.12
            light.minExposure = linear ? 0.45 : 0.8
            light.maxExposure = linear ? 1.5 : 1.25
        } else if interior {
            light.key = linear ? 0.075 : 0.2
            light.minExposure = linear ? 0.45 : 0.85
            light.maxExposure = linear ? 4 : 3
        } else if night {
            // Moonlight: lifted until it reads, but kept dim and blue so night stays night
            // and pale things do not burn out.
            light.key = linear ? 0.05 : 0.17
            light.minExposure = linear ? 0.45 : 0.85
            light.maxExposure = linear ? 3.2 : 2.6
        } else if look.underwater {
            light.key = linear ? 0.16 : 0.34
            light.minExposure = linear ? 0.45 : 0.85
            light.maxExposure = linear ? 2.5 : 2
        } else {
            light.key = linear ? 0.24 : 0.44
            light.minExposure = linear ? 0.45 : 0.78
            light.maxExposure = linear ? 1.8 : 1.4
        }
        return light
    }

    public init(toSun: SIMD3<Float>, sun: SIMD3<Float>, skyAmbient: SIMD3<Float>, groundAmbient: SIMD3<Float>, fog: SIMD3<Float>, fogDensity: Float, skyTop: SIMD3<Float>, skyHorizon: SIMD3<Float>, water: SIMD3<Float>, stars: Float, clouds: Float, showSun: Bool, showMoon: Bool, underwater: Bool, exposure: Float, linear: Bool, key: Float = 0.24, minExposure: Float = 0.45, maxExposure: Float = 1.8, space: Bool = false) {
        self.toSun = toSun
        self.sun = sun
        self.skyAmbient = skyAmbient
        self.groundAmbient = groundAmbient
        self.fog = fog
        self.fogDensity = fogDensity
        self.skyTop = skyTop
        self.skyHorizon = skyHorizon
        self.water = water
        self.stars = stars
        self.clouds = clouds
        self.showSun = showSun
        self.showMoon = showMoon
        self.underwater = underwater
        self.exposure = exposure
        self.linear = linear
        self.key = key
        self.minExposure = minExposure
        self.maxExposure = maxExposure
        self.space = space
    }
}

/// The finish of a 3D style.
public struct Look3D: Equatable {
    /// Cel-shading bands (0 = smooth light).
    public var toonBands: Int
    /// Ink line width in pixels per 360 pixels of image height (0 = none).
    public var outline: Float
    public var specular: Float
    public var rim: Float
    public var saturation: Float
    public var contrast: Float
    public var bloom: Float
    public var vignette: Float
    public var grain: Float
    /// Miniature depth of field: sharp at the subject, soft near and far.
    public var tiltShift: Float
    public var linear: Bool

    public static let toon = Look3D(toonBands: 3, outline: 1.3, specular: 0.55, rim: 0.3, saturation: 1.12, contrast: 1.04, bloom: 0.12, vignette: 0.12,
                             grain: 0, tiltShift: 0, linear: false)
    public static let realistic = Look3D(toonBands: 0, outline: 0, specular: 0.9, rim: 0.08, saturation: 0.96, contrast: 1.06, bloom: 0.3, vignette: 0.28,
                                  grain: 0.02, tiltShift: 0.25, linear: true)
    public static let hd2D = Look3D(toonBands: 0, outline: 0, specular: 0.45, rim: 0.12, saturation: 1.12, contrast: 1.06, bloom: 0.55, vignette: 0.32,
                             grain: 0, tiltShift: 1, linear: true)

    public static func forStyle(_ style: VideoBrief.Style) -> Look3D {
        switch style {
        case .realistic: return .realistic
        case .hd2D: return .hd2D
        default: return .toon
        }
    }

    public init(toonBands: Int, outline: Float, specular: Float, rim: Float, saturation: Float, contrast: Float, bloom: Float, vignette: Float, grain: Float, tiltShift: Float, linear: Bool) {
        self.toonBands = toonBands
        self.outline = outline
        self.specular = specular
        self.rim = rim
        self.saturation = saturation
        self.contrast = contrast
        self.bloom = bloom
        self.vignette = vignette
        self.grain = grain
        self.tiltShift = tiltShift
        self.linear = linear
    }
}

/// A soft dark patch on the ground under an actor.
public struct ShadowBlob {
    public var x: Float
    public var z: Float
    public var radius: Float
    public var strength: Float

    public init(x: Float, z: Float, radius: Float, strength: Float) {
        self.x = x
        self.z = z
        self.radius = radius
        self.strength = strength
    }
}

/// A small CPU rasteriser for the 3D styles: depth-buffered triangles with smooth or cel
/// shading, fog, a procedural sky, ink outlines, depth of field and bloom. The app renders
/// 3D with SceneKit on the GPU; this draws the same scene anywhere (tests, previews, and
/// a fallback when the GPU path is not available).
public final class SoftRaster3D {
    public let width: Int
    public let height: Int
    public var rgb: [Float]
    public var depth: [Float]
    public var group: [Int32]
    public let camera: Camera3D
    public let basis: Camera3D.Basis
    public let focal: Float
    public let light: Light3D
    public let look: Look3D
    public var blobs: [ShadowBlob] = []
    /// Seconds, for moving water.
    public var time: Float = 0

    public init(width: Int, height: Int, camera: Camera3D, light: Light3D, look: Look3D) {
        self.width = Swift.max(width, 4)
        self.height = Swift.max(height, 4)
        self.camera = camera
        basis = camera.basis
        focal = camera.focal(height: Swift.max(height, 4))
        self.light = light
        self.look = look
        let n: Int = self.width * self.height
        rgb = [Float](repeating: 0, count: n * 3)
        depth = [Float](repeating: .greatestFiniteMagnitude, count: n)
        group = [Int32](repeating: -1, count: n)
    }

    public static func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float {
        let t: Float = Swift.min(Swift.max((x - a) / (b - a), 0), 1)
        return t * t * (3 - 2 * t)
    }

    // MARK: Sky

    /// Colour of the sky in a view direction.
    public func skyColor(_ d: SIMD3<Float>, seed: UInt64) -> SIMD3<Float> {
        let l: Light3D = light
        let e: Float = d.y
        var c: SIMD3<Float>
        if l.underwater {
            let k: Float = SoftRaster3D.smooth(-0.3, 0.8, e)
            c = l.fog + (l.skyTop - l.fog) * k
            // Light shafts from the surface.
            let shaft: Float = sinf(d.x * 14 + d.z * 5) * 0.5 + 0.5
            c = c + l.skyHorizon * (powf(shaft, 6) * Swift.max(e, 0) * 0.25)
            return c
        }
        let up: Float = powf(Swift.abs(e), 0.55)
        c = l.skyHorizon + (l.skyTop - l.skyHorizon) * up
        if e < 0 && !l.space {
            c = l.skyHorizon + (l.fog - l.skyHorizon) * Swift.min(-e * 4, 1)
        }
        let sd: Float = d.x * l.toSun.x + d.y * l.toSun.y + d.z * l.toSun.z
        if l.showSun {
            if sd > 0.9994 { c = l.sun * 1.6 + SIMD3<Float>(repeating: 0.4) }
            let glow: Float = powf(Swift.max(sd, 0), 48) * 0.35 + powf(Swift.max(sd, 0), 6) * 0.08
            c = c + l.sun * glow
        }
        if l.showMoon && !l.showSun {
            let m = SIMD3<Float>(-0.45, 0.42, -0.79)
            let md: Float = d.x * m.x + d.y * m.y + d.z * m.z
            if md > 0.9992 { c = SIMD3<Float>(0.95, 0.95, 0.88) } else { c = c + SIMD3<Float>(0.5, 0.55, 0.7) * (powf(Swift.max(md, 0), 80) * 0.25) }
        }
        if l.stars > 0.01 && (e > -0.05 || l.space) {
            let q: Float = 260
            let ix: Int = Int((d.x * q).rounded())
            let iy: Int = Int((d.y * q).rounded())
            let iz: Int = Int((d.z * q).rounded())
            let h: Double = VideoRandom.hash(ix &* 7 &+ iz, iy, seed &+ 3)
            if h < Double(l.stars) * 0.012 {
                let b: Float = Float(VideoRandom.hash(ix, iy &+ iz, seed &+ 4)) * 0.7 + 0.3
                c = c + SIMD3<Float>(repeating: b * l.stars)
            }
        }
        if l.clouds > 0.01 && e > 0.015 {
            let u: Double = Double(d.x / e) * 0.35
            let v: Double = Double(d.z / e) * 0.35
            let n: Float = Float(VideoNoise.fractal(u + 13, v + 7, octaves: 4, seed: seed &+ 11))
            let threshold: Float = 1 - l.clouds * 0.62
            let cover: Float = SoftRaster3D.smooth(threshold, threshold + 0.16, n) * SoftRaster3D.smooth(0.015, 0.2, e)
            if cover > 0 {
                let litHorizon: SIMD3<Float> = l.skyHorizon * 0.35
                let litSun: SIMD3<Float> = l.sun * 0.45
                let litAmbient: SIMD3<Float> = l.skyAmbient * 0.35
                let lit: SIMD3<Float> = litHorizon + litSun + litAmbient
                let shade: SIMD3<Float> = lit * (0.78 + 0.22 * SoftRaster3D.smooth(threshold, threshold + 0.4, n))
                c = c + (shade - c) * (cover * 0.9)
            }
        }
        return c
    }

    public func clearSky(seed: UInt64) {
        let cx: Float = Float(width) * 0.5
        let cy: Float = Float(height) * 0.5
        let b: Camera3D.Basis = basis
        let f: Float = focal
        let w: Int = width
        let h: Int = height
        // The sky changes slowly: shade every other pixel and fill in.
        rgb.withUnsafeMutableBufferPointer { (out: inout UnsafeMutableBufferPointer<Float>) in
            var y: Int = 0
            while y < h {
                var x: Int = 0
                while x < w {
                    let sx: Float = (Float(x) + 1 - cx) / f
                    let sy: Float = (cy - Float(y) - 1) / f
                    var d: SIMD3<Float> = b.forward + b.right * sx + b.up * sy
                    let len: Float = (d.x * d.x + d.y * d.y + d.z * d.z).squareRoot()
                    d = d / len
                    let c: SIMD3<Float> = skyColor(d, seed: seed)
                    for yy in y..<Swift.min(y + 2, h) {
                        for xx in x..<Swift.min(x + 2, w) {
                            let i: Int = (yy * w + xx) * 3
                            out[i] = c.x
                            out[i + 1] = c.y
                            out[i + 2] = c.z
                        }
                    }
                    x += 2
                }
                y += 2
            }
        }
    }

    // MARK: Triangles

    /// A vertex in camera space with its world attributes.
    public struct CV {
        public var c: SIMD3<Float>
        public var w: SIMD3<Float>
        public var n: SIMD3<Float>
        public var col: SIMD3<Float>

        public init(c: SIMD3<Float>, w: SIMD3<Float>, n: SIMD3<Float>, col: SIMD3<Float>) {
            self.c = c
            self.w = w
            self.n = n
            self.col = col
        }
    }

    public func draw(_ item: Draw3D) {
        let mesh: MeshData = item.mesh
        let count: Int = mesh.positions.count
        guard count > 0, mesh.indices.count >= 3 else { return }
        var cvs: [CV] = []
        cvs.reserveCapacity(count)
        let b: Camera3D.Basis = basis
        let eye: SIMD3<Float> = camera.eye
        let m: RigMatrix = item.transform
        let colours: [SIMD3<Float>]? = item.vertexColors
        for i in 0..<count {
            let wp: SIMD3<Float> = m.point(mesh.positions[i])
            let n: SIMD3<Float> = i < mesh.normals.count ? m.normal(mesh.normals[i]) : SIMD3(0, 1, 0)
            let v: SIMD3<Float> = wp - eye
            let c = SIMD3<Float>(v.x * b.right.x + v.y * b.right.y + v.z * b.right.z,
                                 v.x * b.up.x + v.y * b.up.y + v.z * b.up.z,
                                 v.x * b.forward.x + v.y * b.forward.y + v.z * b.forward.z)
            var col: SIMD3<Float> = item.color
            if let cs = colours, i < cs.count { col = cs[i] }
            cvs.append(CV(c: c, w: wp, n: n, col: col))
        }
        let near: Float = camera.near
        let slopeX: Float = Float(width) * 0.5 / focal + 0.05
        let slopeY: Float = Float(height) * 0.5 / focal + 0.05
        // A method, not one big closure: Swift Playground type-checks a closure's whole body as a
        // single expression under a small memory limit.
        mesh.indices.withUnsafeBufferPointer { (idx: UnsafeBufferPointer<UInt32>) -> Void in
            drawTriangles(idx, cvs, near: near, slopeX: slopeX, slopeY: slopeY, item: item)
        }
    }

    private func drawTriangles(_ idx: UnsafeBufferPointer<UInt32>, _ cvs: [CV], near: Float, slopeX: Float, slopeY: Float, item: Draw3D) {
        var t: Int = 0
        while t + 2 < idx.count {
            let a: CV = cvs[Int(idx[t])]
            let bb: CV = cvs[Int(idx[t + 1])]
            let c: CV = cvs[Int(idx[t + 2])]
            t += 3
            // Off to one side of the view: skip.
            if Self.culled(a.c, bb.c, c.c, near: near, slopeX: slopeX, slopeY: slopeY) { continue }
            clipAndRaster(a, bb, c, item: item)
        }
    }

    /// The whole triangle (camera space) lies behind the camera or beyond one side of the view.
    public static func culled(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, near: Float, slopeX: Float, slopeY: Float) -> Bool {
        if a.z < near && b.z < near && c.z < near { return true }
        let ax: Float = a.z * slopeX
        let bx: Float = b.z * slopeX
        let cx: Float = c.z * slopeX
        if a.x > ax && b.x > bx && c.x > cx { return true }
        if a.x < -ax && b.x < -bx && c.x < -cx { return true }
        let ay: Float = a.z * slopeY
        let by: Float = b.z * slopeY
        let cy: Float = c.z * slopeY
        if a.y > ay && b.y > by && c.y > cy { return true }
        if a.y < -ay && b.y < -by && c.y < -cy { return true }
        return false
    }

    public func lerp(_ p: CV, _ q: CV, _ t: Float) -> CV {
        let c: SIMD3<Float> = p.c + (q.c - p.c) * t
        let w: SIMD3<Float> = p.w + (q.w - p.w) * t
        let n: SIMD3<Float> = p.n + (q.n - p.n) * t
        let col: SIMD3<Float> = p.col + (q.col - p.col) * t
        return CV(c: c, w: w, n: n, col: col)
    }

    public func clipAndRaster(_ a: CV, _ b: CV, _ c: CV, item: Draw3D) {
        let near: Float = camera.near
        let ia: Bool = a.c.z >= near
        let ib: Bool = b.c.z >= near
        let ic: Bool = c.c.z >= near
        let inside: Int = (ia ? 1 : 0) + (ib ? 1 : 0) + (ic ? 1 : 0)
        if inside == 3 {
            raster(a, b, c, item: item)
            return
        }
        // Rotate so the odd vertex comes first.
        var p0: CV = a
        var p1: CV = b
        var p2: CV = c
        if inside == 1 {
            if ib { p0 = b; p1 = c; p2 = a } else if ic { p0 = c; p1 = a; p2 = b }
            let t1: Float = (near - p0.c.z) / (p1.c.z - p0.c.z)
            let t2: Float = (near - p0.c.z) / (p2.c.z - p0.c.z)
            raster(p0, lerp(p0, p1, t1), lerp(p0, p2, t2), item: item)
        } else if inside == 2 {
            if !ib { p0 = b; p1 = c; p2 = a } else if !ic { p0 = c; p1 = a; p2 = b }
            // p0 is behind.
            let t1: Float = (near - p0.c.z) / (p1.c.z - p0.c.z)
            let t2: Float = (near - p0.c.z) / (p2.c.z - p0.c.z)
            let q1: CV = lerp(p0, p1, t1)
            let q2: CV = lerp(p0, p2, t2)
            raster(q1, p1, p2, item: item)
            raster(q1, p2, q2, item: item)
        }
    }

    public func raster(_ a: CV, _ b: CV, _ c: CV, item: Draw3D) {
        let cx: Float = Float(width) * 0.5
        let cy: Float = Float(height) * 0.5
        let f: Float = focal
        let ax: Float = cx + a.c.x / a.c.z * f
        let ay: Float = cy - a.c.y / a.c.z * f
        let bx: Float = cx + b.c.x / b.c.z * f
        let by: Float = cy - b.c.y / b.c.z * f
        let qx: Float = cx + c.c.x / c.c.z * f
        let qy: Float = cy - c.c.y / c.c.z * f
        let area: Float = (bx - ax) * (qy - ay) - (by - ay) * (qx - ax)
        if Swift.abs(area) < 1e-8 { return }
        let minX: Int = Swift.max(Int(Swift.min(ax, Swift.min(bx, qx)).rounded(.down)), 0)
        let maxX: Int = Swift.min(Int(Swift.max(ax, Swift.max(bx, qx)).rounded(.up)), width - 1)
        let minY: Int = Swift.max(Int(Swift.min(ay, Swift.min(by, qy)).rounded(.down)), 0)
        let maxY: Int = Swift.min(Int(Swift.max(ay, Swift.max(by, qy)).rounded(.up)), height - 1)
        if minX > maxX || minY > maxY { return }
        let inv: Float = 1 / area
        let iza: Float = 1 / a.c.z
        let izb: Float = 1 / b.c.z
        let izc: Float = 1 / c.c.z
        let wa: SIMD3<Float> = a.w * iza
        let wb: SIMD3<Float> = b.w * izb
        let wc: SIMD3<Float> = c.w * izc
        let na: SIMD3<Float> = a.n * iza
        let nb: SIMD3<Float> = b.n * izb
        let nc: SIMD3<Float> = c.n * izc
        let ca: SIMD3<Float> = a.col * iza
        let cb: SIMD3<Float> = b.col * izb
        let cc: SIMD3<Float> = c.col * izc
        let w: Int = width
        let g: Int32 = item.group
        let finish: Finish3D = item.finish
        for y in minY...maxY {
            let py: Float = Float(y) + 0.5
            for x in minX...maxX {
                let px: Float = Float(x) + 0.5
                var w0: Float = (bx - px) * (qy - py) - (by - py) * (qx - px)
                var w1: Float = (qx - px) * (ay - py) - (qy - py) * (ax - px)
                var w2: Float = (ax - px) * (by - py) - (ay - py) * (bx - px)
                w0 *= inv
                w1 *= inv
                w2 *= inv
                if w0 < 0 || w1 < 0 || w2 < 0 { continue }
                let iz: Float = w0 * iza + w1 * izb + w2 * izc
                let z: Float = 1 / iz
                let i: Int = y * w + x
                if z >= depth[i] { continue }
                let world: SIMD3<Float> = (wa * w0 + wb * w1 + wc * w2) * z
                let normal: SIMD3<Float> = (na * w0 + nb * w1 + nc * w2) * z
                let base: SIMD3<Float> = (ca * w0 + cb * w1 + cc * w2) * z
                let col: SIMD3<Float> = shade(world: world, normal: normal, base: base, finish: finish, distance: z)
                depth[i] = z
                group[i] = g
                rgb[i * 3] = col.x
                rgb[i * 3 + 1] = col.y
                rgb[i * 3 + 2] = col.z
            }
        }
    }

    // MARK: Shading

    public func shade(world: SIMD3<Float>, normal: SIMD3<Float>, base: SIMD3<Float>, finish: Finish3D, distance: Float) -> SIMD3<Float> {
        let l: Light3D = light
        var n: SIMD3<Float> = normal
        let nl: Float = (n.x * n.x + n.y * n.y + n.z * n.z).squareRoot()
        n = nl > 1e-6 ? n / nl : SIMD3(0, 1, 0)
        var v: SIMD3<Float> = camera.eye - world
        let vl: Float = (v.x * v.x + v.y * v.y + v.z * v.z).squareRoot()
        v = vl > 1e-6 ? v / vl : SIMD3(0, 0, 1)
        var nv: Float = n.x * v.x + n.y * v.y + n.z * v.z
        if nv < 0 {
            // Seeing the back of a thin part: light it as its front.
            n = -n
            nv = -nv
        }
        var col: SIMD3<Float>
        if finish == .emissive {
            col = base * 1.15
        } else {
            var ndl: Float = Swift.max(n.x * l.toSun.x + n.y * l.toSun.y + n.z * l.toSun.z, 0)
            if look.toonBands > 0 {
                // Two hard steps with a hint of softness.
                let lit: Float = SoftRaster3D.smooth(0.08, 0.16, ndl)
                let full: Float = SoftRaster3D.smooth(0.5, 0.58, ndl)
                ndl = 0.45 * lit + 0.55 * full
            }
            var shadow: Float = 1
            if finish == .ground && !blobs.isEmpty {
                for blob in blobs {
                    let dx: Float = world.x - blob.x
                    let dz: Float = world.z - blob.z
                    let d2: Float = (dx * dx + dz * dz) / (blob.radius * blob.radius)
                    if d2 < 1 { shadow *= 1 - blob.strength * (1 - d2) * (1 - d2) }
                }
            }
            var tex: SIMD3<Float> = base
            if finish == .ground {
                // Fine detail the coarse ground grid cannot carry: soft mottling at two scales.
                let mottle: Float = Float(VideoNoise.value(Double(world.x) * 0.9, Double(world.z) * 0.9, seed: 5))
                let fine: Float = Float(VideoNoise.value(Double(world.x) * 4.1, Double(world.z) * 4.1, seed: 9))
                tex = base * (0.86 + 0.16 * mottle + 0.1 * fine)
            }
            let hemi: Float = n.y * 0.5 + 0.5
            let ambient: SIMD3<Float> = l.groundAmbient + (l.skyAmbient - l.groundAmbient) * hemi
            let diffuse: SIMD3<Float> = l.sun * (ndl * shadow)
            col = tex * (ambient * (0.55 + 0.45 * shadow) + diffuse)
            // Highlights.
            var shininess: Float = 0
            var strength: Float = 0
            switch finish {
            case .plastic: shininess = 40; strength = 0.35
            case .metal: shininess = 60; strength = 0.9
            case .glass: shininess = 120; strength = 1.0
            case .water: shininess = 200; strength = 1.5
            case .wood, .stone: shininess = 12; strength = 0.06
            default: break
            }
            if strength > 0 && look.specular > 0 && ndl > 0 {
                let hx: Float = l.toSun.x + v.x
                let hy: Float = l.toSun.y + v.y
                let hz: Float = l.toSun.z + v.z
                let hl: Float = (hx * hx + hy * hy + hz * hz).squareRoot()
                let nh: Float = Swift.max((n.x * hx + n.y * hy + n.z * hz) / Swift.max(hl, 1e-6), 0)
                var s: Float = powf(nh, shininess) * strength * look.specular
                if look.toonBands > 0 { s = SoftRaster3D.smooth(0.35, 0.45, s) * strength * 0.6 }
                let tint: SIMD3<Float> = finish == .metal ? base * 0.6 + SIMD3<Float>(repeating: 0.4) : SIMD3<Float>(repeating: 1)
                col = col + l.sun * tint * (s * shadow)
            }
            if finish == .metal {
                // Metal mirrors the sky a little.
                col = col + l.skyHorizon * (0.18 * (1 - nv))
            }
            if look.rim > 0 {
                let rim: Float = powf(1 - nv, 3) * look.rim
                col = col + l.skyAmbient * rim
            }
        }
        if finish == .water {
            // Moving ripples tilt the surface; the sky shows in it at grazing angles and the
            // sun leaves a glitter path.
            let wx: Double = Double(world.x) * 0.8 + Double(time) * 0.6
            let wz: Double = Double(world.z) * 0.8 - Double(time) * 0.4
            let rx: Float = Float(VideoNoise.value(wx, wz, seed: 21)) - 0.5
            let rz: Float = Float(VideoNoise.value(wx + 17, wz + 5, seed: 22)) - 0.5
            var wn = SIMD3<Float>(rx * 0.35, 1, rz * 0.35)
            wn = wn / (wn.x * wn.x + wn.y * wn.y + wn.z * wn.z).squareRoot()
            let wnv: Float = Swift.max(wn.x * v.x + wn.y * v.y + wn.z * v.z, 0.02)
            let fresnel: Float = 0.04 + 0.96 * powf(1 - wnv, 5)
            let r: SIMD3<Float> = wn * (2 * wnv) - v
            let sky: SIMD3<Float> = skyColor(SIMD3(r.x, Swift.abs(r.y), r.z), seed: 1)
            col = col + (sky - col) * Swift.min(fresnel * 0.6 + 0.08, 0.62)
            let hx: Float = l.toSun.x + v.x
            let hy: Float = l.toSun.y + v.y
            let hz: Float = l.toSun.z + v.z
            let hl: Float = Swift.max((hx * hx + hy * hy + hz * hz).squareRoot(), 1e-6)
            let glint: Float = powf(Swift.max((wn.x * hx + wn.y * hy + wn.z * hz) / hl, 0), 260)
            col = col + l.sun * (glint * 2.5)
        }
        // Aerial perspective.
        if l.fogDensity > 0 {
            let fog: Float = 1 - expf(-distance * l.fogDensity)
            col = col + (l.fog - col) * fog
        }
        return col
    }

    // MARK: Sprites and particles

    /// A picture standing upright in the scene, facing the camera, feet at `feet`, pixel-crisp
    /// (whole-number scale), hidden by anything nearer (pixel sprites in the HD-2D style).
    public func drawSprite(_ img: PixelImage, feet: SIMD3<Float>, heightMetres: Float, contentRows: Int, tint: SIMD3<Float>, group g: Int32 = 0) {
        guard let p = camera.project(feet, width: width, height: height) else { return }
        let pixels: Float = heightMetres * focal / p.depth
        let s: Int = Swift.max(1, Int((pixels / Float(Swift.max(contentRows, 1))).rounded()))
        let x0: Int = Int(p.x.rounded()) - img.width * s / 2
        let bottomPad: Int = 0
        let y0: Int = Int(p.y.rounded()) - img.height * s + bottomPad
        let z: Float = p.depth
        let lin: Bool = light.linear
        for sy in 0..<img.height {
            for sx in 0..<img.width {
                let k: Int = (sy * img.width + sx) * 4
                let alpha: UInt8 = img.rgba[k + 3]
                if alpha < 128 { continue }
                var c = SIMD3<Float>(Float(img.rgba[k]) / 255, Float(img.rgba[k + 1]) / 255, Float(img.rgba[k + 2]) / 255)
                if lin { c = SIMD3<Float>(powf(c.x, 2.2), powf(c.y, 2.2), powf(c.z, 2.2)) }
                c = c * tint
                if light.fogDensity > 0 {
                    let fog: Float = 1 - expf(-z * light.fogDensity)
                    c = c + (light.fog - c) * fog
                }
                for yy in 0..<s {
                    let y: Int = y0 + sy * s + yy
                    if y < 0 || y >= height { continue }
                    for xx in 0..<s {
                        let x: Int = x0 + sx * s + xx
                        if x < 0 || x >= width { continue }
                        let i: Int = y * width + x
                        if z >= depth[i] { continue }
                        depth[i] = z
                        group[i] = g
                        rgb[i * 3] = c.x
                        rgb[i * 3 + 1] = c.y
                        rgb[i * 3 + 2] = c.z
                    }
                }
            }
        }
    }

    /// A soft round particle (sparkle, smoke, bubble…) blended over the scene.
    public func drawGlow(at p: SIMD3<Float>, radiusMetres: Float, color: SIMD3<Float>, alpha: Float, additive: Bool) {
        guard let s = camera.project(p, width: width, height: height) else { return }
        let r: Float = Swift.max(radiusMetres * focal / s.depth, 0.7)
        let x0: Int = Swift.max(Int((s.x - r).rounded(.down)), 0)
        let x1: Int = Swift.min(Int((s.x + r).rounded(.up)), width - 1)
        let y0: Int = Swift.max(Int((s.y - r).rounded(.down)), 0)
        let y1: Int = Swift.min(Int((s.y + r).rounded(.up)), height - 1)
        if x0 > x1 || y0 > y1 { return }
        for y in y0...y1 {
            for x in x0...x1 {
                let i: Int = y * width + x
                if s.depth > depth[i] { continue }
                let dx: Float = (Float(x) + 0.5 - s.x) / r
                let dy: Float = (Float(y) + 0.5 - s.y) / r
                let d2: Float = dx * dx + dy * dy
                if d2 >= 1 { continue }
                let k: Float = alpha * (1 - d2) * (1 - d2)
                if additive {
                    rgb[i * 3] += color.x * k
                    rgb[i * 3 + 1] += color.y * k
                    rgb[i * 3 + 2] += color.z * k
                } else {
                    rgb[i * 3] += (color.x - rgb[i * 3]) * k
                    rgb[i * 3 + 1] += (color.y - rgb[i * 3 + 1]) * k
                    rgb[i * 3 + 2] += (color.z - rgb[i * 3 + 2]) * k
                }
            }
        }
    }

    // MARK: Finishing

    /// Box blur of an RGB buffer (separable, `radius` pixels, two passes).
    public static func blur(_ src: [Float], width: Int, height: Int, radius: Int) -> [Float] {
        guard radius > 0 else { return src }
        var a: [Float] = src
        var b: [Float] = src
        let r: Int = radius
        let norm: Float = 1 / Float(2 * r + 1)
        for _ in 0..<2 {
            // Horizontal.
            for y in 0..<height {
                var s0: Float = 0, s1: Float = 0, s2: Float = 0
                for k in -r...r {
                    let x: Int = Swift.min(Swift.max(k, 0), width - 1)
                    let i: Int = (y * width + x) * 3
                    s0 += a[i]; s1 += a[i + 1]; s2 += a[i + 2]
                }
                for x in 0..<width {
                    let o: Int = (y * width + x) * 3
                    b[o] = s0 * norm; b[o + 1] = s1 * norm; b[o + 2] = s2 * norm
                    let xo: Int = Swift.max(x - r, 0)
                    let xi: Int = Swift.min(x + r + 1, width - 1)
                    let io: Int = (y * width + xo) * 3
                    let ii: Int = (y * width + xi) * 3
                    s0 += a[ii] - a[io]; s1 += a[ii + 1] - a[io + 1]; s2 += a[ii + 2] - a[io + 2]
                }
            }
            // Vertical.
            for x in 0..<width {
                var s0: Float = 0, s1: Float = 0, s2: Float = 0
                for k in -r...r {
                    let y: Int = Swift.min(Swift.max(k, 0), height - 1)
                    let i: Int = (y * width + x) * 3
                    s0 += b[i]; s1 += b[i + 1]; s2 += b[i + 2]
                }
                for y in 0..<height {
                    let o: Int = (y * width + x) * 3
                    a[o] = s0 * norm; a[o + 1] = s1 * norm; a[o + 2] = s2 * norm
                    let yo: Int = Swift.max(y - r, 0)
                    let yi: Int = Swift.min(y + r + 1, height - 1)
                    let io: Int = (yo * width + x) * 3
                    let ii: Int = (yi * width + x) * 3
                    s0 += b[ii] - b[io]; s1 += b[ii + 1] - b[io + 1]; s2 += b[ii + 2] - b[io + 2]
                }
            }
        }
        return a
    }

    /// Ink lines, depth of field, bloom, tone mapping and grading; `focusDepth` is the
    /// distance to the subject (for the miniature look).
    public func finish(focusDepth: Float, fade: Float = 0, fadeWhite: Bool = false, seed: UInt64 = 0) -> PixelImage {
        let w: Int = width
        let h: Int = height
        let scale: Float = Float(h) / 360
        // Ink outlines where an outlined object meets something farther away.
        if look.outline > 0 {
            let reach: Int = Swift.max(1, Int((look.outline * scale).rounded()))
            var ink: [Bool] = [Bool](repeating: false, count: w * h)
            for y in 0..<h {
                for x in 0..<w {
                    let i: Int = y * w + x
                    let g: Int32 = group[i]
                    if g <= 0 { continue }
                    let d: Float = depth[i]
                    var edge: Bool = false
                    for (ox, oy) in [(reach, 0), (-reach, 0), (0, reach), (0, -reach)] {
                        let nx: Int = x + ox
                        let ny: Int = y + oy
                        if nx < 0 || ny < 0 || nx >= w || ny >= h { continue }
                        let j: Int = ny * w + nx
                        let dj: Float = depth[j]
                        if group[j] != g && dj > d + 0.02 * d + 0.03 { edge = true; break }
                        if dj > d * 1.12 + 0.15 { edge = true; break }
                    }
                    ink[i] = edge
                }
            }
            for i in 0..<(w * h) where ink[i] {
                rgb[i * 3] *= 0.18
                rgb[i * 3 + 1] *= 0.16
                rgb[i * 3 + 2] *= 0.2
            }
        }
        // Depth of field.
        if look.tiltShift > 0 {
            let radius: Int = Swift.max(1, Int((2.2 * scale).rounded()))
            let soft: [Float] = SoftRaster3D.blur(rgb, width: w, height: h, radius: radius)
            let focus: Float = Swift.max(focusDepth, 0.5)
            for y in 0..<h {
                let band: Float = SoftRaster3D.smooth(0.3, 0.5, Swift.abs(Float(y) / Float(h) - 0.55)) * look.tiltShift
                for x in 0..<w {
                    let i: Int = y * w + x
                    let d: Float = depth[i] == .greatestFiniteMagnitude ? focus * 8 : depth[i]
                    let coc: Float = Swift.min(Swift.abs(d - focus) / (focus * 1.2), 1) * look.tiltShift
                    let k: Float = Swift.min(Swift.max(coc, band), 1)
                    if k <= 0.01 { continue }
                    rgb[i * 3] += (soft[i * 3] - rgb[i * 3]) * k
                    rgb[i * 3 + 1] += (soft[i * 3 + 1] - rgb[i * 3 + 1]) * k
                    rgb[i * 3 + 2] += (soft[i * 3 + 2] - rgb[i * 3 + 2]) * k
                }
            }
        }
        // Bloom: bright parts glow.
        if look.bloom > 0 {
            var bright = [Float](repeating: 0, count: w * h * 3)
            let threshold: Float = light.linear ? 0.9 : 0.82
            for i in 0..<(w * h) {
                let r: Float = rgb[i * 3], g: Float = rgb[i * 3 + 1], b: Float = rgb[i * 3 + 2]
                let lum: Float = 0.2126 * r + 0.7152 * g + 0.0722 * b
                if lum > threshold {
                    let k: Float = (lum - threshold) / Swift.max(lum, 1e-4)
                    bright[i * 3] = r * k; bright[i * 3 + 1] = g * k; bright[i * 3 + 2] = b * k
                }
            }
            let radius: Int = Swift.max(2, Int((6 * scale).rounded()))
            let glow: [Float] = SoftRaster3D.blur(bright, width: w, height: h, radius: radius)
            for i in 0..<(w * h * 3) { rgb[i] += glow[i] * look.bloom }
        }
        var img = PixelImage(width: w, height: h)
        let exposure: Float = light.exposure * meteredExposure()
        // A method, not one big closure (Swift Playground's type-checker memory limit).
        img.rgba.withUnsafeMutableBufferPointer { (out: inout UnsafeMutableBufferPointer<UInt8>) -> Void in
            toneMap(into: out, exposure: exposure, fade: fade, fadeWhite: fadeWhite, seed: seed)
        }
        return img
    }

    /// Exposure, tone curve, saturation, contrast, vignette, grain and fade, into RGBA bytes.
    private func toneMap(into out: UnsafeMutableBufferPointer<UInt8>, exposure: Float, fade: Float, fadeWhite: Bool, seed: UInt64) {
        let w: Int = width
        let h: Int = height
        let sat: Float = look.saturation
        let contrast: Float = look.contrast
        let lin: Bool = light.linear
        for y in 0..<h {
            for x in 0..<w {
                let i: Int = y * w + x
                var r: Float = rgb[i * 3] * exposure
                var g: Float = rgb[i * 3 + 1] * exposure
                var b: Float = rgb[i * 3 + 2] * exposure
                if lin {
                    // Filmic curve, then back to display gamma.
                    r = SoftRaster3D.filmic(r)
                    g = SoftRaster3D.filmic(g)
                    b = SoftRaster3D.filmic(b)
                    r = powf(r, 1 / 2.2)
                    g = powf(g, 1 / 2.2)
                    b = powf(b, 1 / 2.2)
                } else {
                    // Roll the brightest colours off instead of clipping them flat.
                    r = SoftRaster3D.shoulder(r)
                    g = SoftRaster3D.shoulder(g)
                    b = SoftRaster3D.shoulder(b)
                }
                let lum: Float = 0.2126 * r + 0.7152 * g + 0.0722 * b
                r = lum + (r - lum) * sat
                g = lum + (g - lum) * sat
                b = lum + (b - lum) * sat
                r = (r - 0.5) * contrast + 0.5
                g = (g - 0.5) * contrast + 0.5
                b = (b - 0.5) * contrast + 0.5
                if look.vignette > 0 {
                    let dx: Float = (Float(x) / Float(w) - 0.5) * 1.6
                    let dy: Float = Float(y) / Float(h) - 0.5
                    let v: Float = 1 - look.vignette * SoftRaster3D.smooth(0.25, 0.75, dx * dx + dy * dy)
                    r *= v; g *= v; b *= v
                }
                if look.grain > 0 {
                    let n: Float = (Float(VideoRandom.hash(x, y, seed)) - 0.5) * look.grain * 2
                    r += n; g += n; b += n
                }
                if fade > 0 {
                    let t: Float = fadeWhite ? 1 : 0
                    r += (t - r) * fade; g += (t - g) * fade; b += (t - b) * fade
                }
                let o: Int = i * 4
                out[o] = unitByte(r)
                out[o + 1] = unitByte(g)
                out[o + 2] = unitByte(b)
                out[o + 3] = 255
            }
        }
    }

    /// The exposure correction for the frame: its brightness is metered like a camera
    /// does, the middle (where the subject is) counting three times as much as the edges,
    /// and brought towards the light's key within its limits.
    public func meteredExposure() -> Float {
        let w: Int = width
        let h: Int = height
        let step: Int = Swift.max(1, Int((Float(w * h) / 6000).squareRoot()))
        var logSum: Float = 0
        var weightSum: Float = 0
        var y: Int = 0
        while y < h {
            let dy: Float = Float(y) / Float(h) - 0.5
            var x: Int = 0
            while x < w {
                let dx: Float = Float(x) / Float(w) - 0.5
                let i: Int = y * w + x
                let lum: Float = 0.2126 * rgb[i * 3] + 0.7152 * rgb[i * 3 + 1] + 0.0722 * rgb[i * 3 + 2]
                let weight: Float = 1 + 2 * Swift.max(0, 1 - (dx * dx + dy * dy) * 4)
                logSum += logf(Swift.max(lum * light.exposure, 1e-4)) * weight
                weightSum += weight
                x += step
            }
            y += step
        }
        let average: Float = expf(logSum / Swift.max(weightSum, 1e-6))
        return Swift.min(Swift.max(light.key / Swift.max(average, 1e-4), light.minExposure), light.maxExposure)
    }

    /// Display values above 0.78 bend smoothly towards white (slope 1 at the knee).
    public static func shoulder(_ x: Float) -> Float {
        let knee: Float = 0.78
        if x <= knee { return Swift.max(x, 0) }
        return knee + (1 - knee) * (1 - expf(-(x - knee) / (1 - knee)))
    }

    /// A gentle filmic tone curve (maps 0…∞ to 0…1, keeps mid-tones).
    public static func filmic(_ x: Float) -> Float {
        let v: Float = Swift.max(x, 0)
        let a: Float = v * (2.51 * v + 0.03)
        let b: Float = v * (2.43 * v + 0.59) + 0.14
        return Swift.min(a / b, 1)
    }
}
