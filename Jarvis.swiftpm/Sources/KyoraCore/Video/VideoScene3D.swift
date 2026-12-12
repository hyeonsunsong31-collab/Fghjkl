import Foundation

/// A model standing in a 3D scene: its parts in its own space and where it stands.
public struct Placed3D {
    public var name: String
    public var parts: [ModelSpec.Part]
    public var transform: RigMatrix
    /// Characters and props get ink outlines in the toon style; walls and ground do not.
    public var outline: Bool

    public init(name: String, parts: [ModelSpec.Part], transform: RigMatrix, outline: Bool) {
        self.name = name
        self.parts = parts
        self.transform = transform
        self.outline = outline
    }
}

/// The ground of a 3D scene: a grid of heights with a colour at every vertex.
public struct VideoTerrain {
    public var originX: Float
    public var originZ: Float
    public var cell: Float
    /// Vertices along x and z.
    public var columns: Int
    public var rows: Int
    public var heights: [Float]
    public var colors: [SIMD3<Float>]

    /// Height at a point (bilinear between the grid vertices; 0 outside).
    public func height(x: Float, z: Float) -> Float {
        let gx: Float = (x - originX) / cell
        let gz: Float = (z - originZ) / cell
        guard gx >= 0, gz >= 0, gx <= Float(columns - 1), gz <= Float(rows - 1) else { return 0 }
        let i: Int = Swift.min(Int(gx), columns - 2)
        let j: Int = Swift.min(Int(gz), rows - 2)
        let fx: Float = gx - Float(i)
        let fz: Float = gz - Float(j)
        let a: Float = heights[j * columns + i]
        let b: Float = heights[j * columns + i + 1]
        let c: Float = heights[(j + 1) * columns + i]
        let d: Float = heights[(j + 1) * columns + i + 1]
        let top: Float = a + (b - a) * fx
        let bottom: Float = c + (d - c) * fx
        return top + (bottom - top) * fz
    }

    /// Triangles with smooth normals (colours stay in `colors`, one per vertex).
    public func mesh() -> MeshData {
        var m = MeshData()
        m.positions.reserveCapacity(columns * rows)
        for j in 0..<rows {
            for i in 0..<columns {
                let x: Float = originX + Float(i) * cell
                let z: Float = originZ + Float(j) * cell
                m.positions.append(SIMD3(x, heights[j * columns + i], z))
                let hl: Float = heights[j * columns + Swift.max(i - 1, 0)]
                let hr: Float = heights[j * columns + Swift.min(i + 1, columns - 1)]
                let hd: Float = heights[Swift.max(j - 1, 0) * columns + i]
                let hu: Float = heights[Swift.min(j + 1, rows - 1) * columns + i]
                let n = SIMD3<Float>(hl - hr, 2 * cell, hd - hu)
                let len: Float = (n.x * n.x + n.y * n.y + n.z * n.z).squareRoot()
                m.normals.append(n / Swift.max(len, 1e-6))
                m.uvs.append(SIMD2(Float(i), Float(j)))
            }
        }
        for j in 0..<(rows - 1) {
            for i in 0..<(columns - 1) {
                let a: UInt32 = UInt32(j * columns + i)
                let b: UInt32 = a + 1
                let c: UInt32 = a + UInt32(columns)
                let d: UInt32 = c + 1
                // Counter-clockwise seen from above (+y).
                m.indices += [a, c, b, b, c, d]
            }
        }
        return m
    }

    public init(originX: Float, originZ: Float, cell: Float, columns: Int, rows: Int, heights: [Float], colors: [SIMD3<Float>]) {
        self.originX = originX
        self.originZ = originZ
        self.cell = cell
        self.columns = columns
        self.rows = rows
        self.heights = heights
        self.colors = colors
    }
}

/// Everything static in a 3D shot: ground, water, scenery and the light.
public struct Scene3D {
    public var setting: String
    public var look: EnvironmentLook
    public var night: Bool
    public var terrain: VideoTerrain?
    /// A water surface at this height over the whole scene.
    public var waterLevel: Float?
    public var props: [Placed3D]
    /// The ground area the scene covers.
    public var minX: Float
    public var maxX: Float
    public var minZ: Float
    public var maxZ: Float

    public init(setting: String, look: EnvironmentLook, night: Bool, terrain: VideoTerrain? = nil, waterLevel: Float? = nil, props: [Placed3D], minX: Float, maxX: Float, minZ: Float, maxZ: Float) {
        self.setting = setting
        self.look = look
        self.night = night
        self.terrain = terrain
        self.waterLevel = waterLevel
        self.props = props
        self.minX = minX
        self.maxX = maxX
        self.minZ = minZ
        self.maxZ = maxZ
    }
}

/// Builds the set of a shot for the 3D styles: terrain shaped by the place (hills, dunes,
/// mountains, a lake basin, a volcano), the paths flattened so characters walk on them,
/// and scenery placed behind and beside the action where it never blocks the view.
public enum VideoScene3D {
    public static func build(_ plan: VideoPlan, shot index: Int) -> Scene3D {
        let shot: VideoShot = plan.shots[Swift.min(Swift.max(index, 0), plan.shots.count - 1)]
        let look: EnvironmentLook = VideoEnvironment.look(setting: shot.setting, timeOfDay: shot.timeOfDay, weather: shot.weather)
        // Lamps and windows glow at night and underground.
        let night: Bool = shot.timeOfDay == "night" || look.interior || look.skyTop.luminance < 0.06
        // Where the action and the camera go during the shot.
        var paths: [[SIMD2<Float>]] = []
        var minX: Float = .greatestFiniteMagnitude
        var maxX: Float = -.greatestFiniteMagnitude
        var minZ: Float = .greatestFiniteMagnitude
        var maxZ: Float = -.greatestFiniteMagnitude
        func include(_ x: Double, _ z: Double) {
            minX = Swift.min(minX, Float(x))
            maxX = Swift.max(maxX, Float(x))
            minZ = Swift.min(minZ, Float(z))
            maxZ = Swift.max(maxZ, Float(z))
        }
        for track in shot.actors {
            var path: [SIMD2<Float>] = []
            for k in track.keys {
                path.append(SIMD2(Float(k.position.x), Float(k.position.z)))
                include(k.position.x, k.position.z)
            }
            if !path.isEmpty { paths.append(path) }
        }
        var eyeMaxZ: Float = -.greatestFiniteMagnitude
        for k in 0...10 {
            let local: Double = shot.duration * Double(k) / 10
            let cam: CameraState = VideoMotion.camera(shot, at: local, seed: plan.seed &+ UInt64(index))
            let eye: P3 = cam.eye
            include(eye.x, cam.target.z)
            minX = Swift.min(minX, Float(eye.x))
            maxX = Swift.max(maxX, Float(eye.x))
            eyeMaxZ = Swift.max(eyeMaxZ, Float(eye.z))
        }
        if !minX.isFinite { minX = -5; maxX = 5; minZ = -2; maxZ = 2 }
        if !eyeMaxZ.isFinite { eyeMaxZ = maxZ + 10 }
        let actionZ: Float = paths.isEmpty ? 0 : (minZ + maxZ) / 2
        var scene = Scene3D(setting: shot.setting, look: look, night: night, terrain: nil, waterLevel: nil, props: [],
                            minX: minX - 70, maxX: maxX + 70, minZ: minZ - 150, maxZ: Swift.max(eyeMaxZ + 12, maxZ + 12))
        let seed: UInt64 = shot.sceneSeed &+ plan.seed
        let setting: String = shot.setting
        if !look.space || setting == "moon" || setting == "mars" {
            if setting != "ocean" && setting != "sky" && setting != "space" {
                scene.terrain = terrain(setting, look: look, scene: scene, paths: paths, actionZ: actionZ, seed: seed)
            }
        } else if setting == "space" && shot.actors.contains(where: { a in a.keys.allSatisfy { Swift.abs($0.position.y) < 0.05 } }) {
            // Someone walks in space: give them a small grey moon to walk on.
            var rock: EnvironmentLook = look
            rock.ground = VColor(hex: "#8E8E94")
            rock.groundAlt = VColor(hex: "#737379")
            scene.terrain = terrain("moon", look: rock, scene: scene, paths: paths, actionZ: actionZ, seed: seed)
        }
        switch setting {
        case "ocean": scene.waterLevel = 0
        case "beach": scene.waterLevel = -0.05
        case "lake": scene.waterLevel = -0.35
        default: break
        }
        let lead: ActorTrack? = shot.focus
        let leadHeight: Float = Float(lead.map { VideoKinds.height($0) } ?? 1.5)
        scene.props = scenery(setting, scene: scene, paths: paths, actionZ: actionZ, actionMinX: minX, actionMaxX: maxX, eyeZ: eyeMaxZ,
                              leadHeight: leadHeight, night: night, seed: seed)
        return scene
    }

    // MARK: Ground

    /// Distance in the ground plane from a point to the nearest actor path.
    public static func distanceToPaths(_ p: SIMD2<Float>, _ paths: [[SIMD2<Float>]]) -> Float {
        var best: Float = .greatestFiniteMagnitude
        for path in paths {
            if path.count == 1 {
                let d: SIMD2<Float> = p - path[0]
                best = Swift.min(best, (d.x * d.x + d.y * d.y).squareRoot())
                continue
            }
            for i in 1..<path.count {
                let a: SIMD2<Float> = path[i - 1]
                let ab: SIMD2<Float> = path[i] - a
                let ap: SIMD2<Float> = p - a
                let len2: Float = ab.x * ab.x + ab.y * ab.y
                var t: Float = len2 > 1e-6 ? (ap.x * ab.x + ap.y * ab.y) / len2 : 0
                t = Swift.min(Swift.max(t, 0), 1)
                let q: SIMD2<Float> = a + ab * t
                let d: SIMD2<Float> = p - q
                best = Swift.min(best, (d.x * d.x + d.y * d.y).squareRoot())
            }
        }
        return best
    }

    public static func smoothstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
        let t: Float = Swift.min(Swift.max((x - a) / (b - a), 0), 1)
        return t * t * (3 - 2 * t)
    }

    public static func vec(_ c: VColor) -> SIMD3<Float> { SIMD3(Float(c.r), Float(c.g), Float(c.b)) }

    public static func mix(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ t: Float) -> SIMD3<Float> {
        let k: Float = Swift.min(Swift.max(t, 0), 1)
        return a + (b - a) * k
    }

    public static func terrain(_ setting: String, look: EnvironmentLook, scene: Scene3D, paths: [[SIMD2<Float>]], actionZ: Float, seed: UInt64) -> VideoTerrain {
        let spanX: Float = scene.maxX - scene.minX
        let spanZ: Float = scene.maxZ - scene.minZ
        let cell: Float = Swift.max(Swift.max(spanX, spanZ) / 110, 0.8)
        let columns: Int = Swift.max(Int((spanX / cell).rounded(.up)) + 1, 2)
        let rows: Int = Swift.max(Int((spanZ / cell).rounded(.up)) + 1, 2)
        var heights = [Float](repeating: 0, count: columns * rows)
        var colors = [SIMD3<Float>](repeating: .zero, count: columns * rows)
        let ground: SIMD3<Float> = vec(look.ground)
        let groundAlt: SIMD3<Float> = vec(look.groundAlt)
        let rock = SIMD3<Float>(0.52, 0.5, 0.48)
        let snow = SIMD3<Float>(0.95, 0.97, 1.0)
        let dirt = SIMD3<Float>(0.72, 0.58, 0.4)
        let asphalt = SIMD3<Float>(0.24, 0.25, 0.28)
        let sand = SIMD3<Float>(0.9, 0.82, 0.6)
        let backZ: Float = actionZ
        let noiseSeed: UInt64 = seed &+ 77
        let centreX: Float = (scene.minX + scene.maxX) / 2
        for j in 0..<rows {
            for i in 0..<columns {
                let x: Float = scene.minX + Float(i) * cell
                let z: Float = scene.minZ + Float(j) * cell
                let p = SIMD2<Float>(x, z)
                let d: Float = distanceToPaths(p, paths)
                // Flat where the characters move, free further away.
                let free: Float = paths.isEmpty ? 1 : smoothstep(3, 11, d)
                let behind: Float = Swift.max(backZ - z, 0)
                let n1: Float = Float(VideoNoise.fractal(Double(x) * 0.045, Double(z) * 0.045, octaves: 3, seed: noiseSeed))
                let n2: Float = Float(VideoNoise.fractal(Double(x) * 0.012, Double(z) * 0.012, octaves: 4, seed: noiseSeed &+ 5))
                let fine: Float = Float(VideoNoise.fractal(Double(x) * 0.35, Double(z) * 0.35, octaves: 2, seed: noiseSeed &+ 9))
                var h: Float = 0
                var c: SIMD3<Float> = mix(ground, groundAlt, smoothstep(0.35, 0.75, n1 * 0.7 + fine * 0.3))
                switch setting {
                case "mountains", "snow":
                    let ridge: Float = 1 - Swift.abs(n2 * 2 - 1)
                    h = (n1 - 0.4) * 1.6 + ridge * ridge * 46 * smoothstep(40, 120, behind) + n2 * 8 * smoothstep(15, 60, behind)
                    let slope: Float = smoothstep(6, 22, h)
                    if setting == "snow" {
                        c = mix(snow, vec(look.groundAlt), fine * 0.35)
                        c = mix(c, rock, slope * 0.35 * (1 - smoothstep(26, 34, h)))
                    } else {
                        c = mix(c, rock, slope)
                        c = mix(c, snow, smoothstep(24, 32, h + fine * 3))
                    }
                case "desert", "mars":
                    let dune: Float = sinf(x * 0.11 + n1 * 4) * 0.5 + 0.5
                    h = dune * 2.2 * (0.4 + n2) + smoothstep(50, 110, behind) * (n2 > 0.55 ? 18 : 3) * n2
                    c = mix(ground, groundAlt, dune * 0.6 + fine * 0.2)
                case "volcano":
                    let vx: Float = x - centreX
                    let vz: Float = z - (backZ - 85)
                    let r: Float = (vx * vx + vz * vz).squareRoot()
                    var cone: Float = 52 * Swift.max(0, 1 - r / 70)
                    if r < 9 { cone -= (9 - r) * 1.4 }
                    h = (n1 - 0.4) * 1.5 + cone + n2 * 6 * smoothstep(10, 50, behind)
                    c = mix(c, SIMD3<Float>(0.18, 0.15, 0.16), smoothstep(8, 30, h))
                    if r < 12 && h > 30 { c = SIMD3<Float>(1.0, 0.42, 0.12) }
                case "beach":
                    // Sand down to the sea behind the action.
                    let shore: Float = smoothstep(6, 18, behind)
                    h = 0.3 * (n1 - 0.5) - shore * 3
                    c = mix(ground, groundAlt, fine * 0.5)
                    c = mix(c, ground * 0.85, smoothstep(2, 6, behind) * (1 - shore))
                case "lake":
                    let basin: Float = smoothstep(9, 16, behind) * (1 - smoothstep(42, 56, behind))
                    h = (n1 - 0.45) * 1.2 - basin * 2.4 + smoothstep(60, 120, behind) * n2 * 22
                    c = mix(c, sand, basin > 0.05 && basin < 0.6 ? 0.7 : 0)
                    c = mix(c, rock, smoothstep(10, 20, h))
                case "moon":
                    h = (n1 - 0.5) * 1.4 + smoothstep(40, 110, behind) * n2 * 10
                    // Craters: rings with a dip inside.
                    let cs: Float = 18
                    let ci: Float = (x / cs).rounded(.down)
                    let cj: Float = (z / cs).rounded(.down)
                    let rnd: Double = VideoRandom.hash(Int(ci), Int(cj), noiseSeed)
                    if rnd < 0.45 {
                        let ccx: Float = (ci + 0.5) * cs
                        let ccz: Float = (cj + 0.5) * cs
                        let cr: Float = 3 + Float(rnd) * 9
                        let dist: Float = ((x - ccx) * (x - ccx) + (z - ccz) * (z - ccz)).squareRoot() / cr
                        if dist < 1.3 {
                            let bowl: Float = dist < 1 ? (dist * dist - 1) * cr * 0.18 : 0
                            let rim: Float = expf(-(dist - 1) * (dist - 1) * 18) * cr * 0.08
                            h += bowl + rim
                            c = mix(c, groundAlt * 0.8, dist < 1 ? 0.4 : 0)
                        }
                    }
                case "underwater":
                    h = sinf(x * 0.7 + n1 * 3) * 0.08 + (n1 - 0.5) * 1.2 + smoothstep(20, 80, behind) * n2 * 14
                    c = mix(ground, groundAlt, fine)
                case "city", "room", "dungeon":
                    h = 0
                    c = setting == "city" ? mix(ground, groundAlt, fine * 0.3) : mix(ground, groundAlt, smoothstep(0.4, 0.6, fine))
                case "road":
                    h = (n1 - 0.45) * 1.4 + smoothstep(30, 100, behind) * n2 * 14
                    c = mix(groundAlt, groundAlt * 0.85, fine)
                default:
                    // Meadows, villages, castles, forests: soft rolling hills.
                    h = (n1 - 0.45) * 1.6 + smoothstep(25, 100, behind) * n2 * 16
                    c = mix(c, c * 0.85, fine * 0.4)
                    if setting == "forest" { c = mix(c, SIMD3<Float>(0.32, 0.26, 0.18), smoothstep(0.6, 0.8, fine) * 0.4) }
                }
                h *= free
                if !paths.isEmpty {
                    // Paths: asphalt roads, dirt tracks.
                    let onPath: Float = 1 - smoothstep(1.4, 2.6, d)
                    switch setting {
                    case "city", "road": c = mix(c, asphalt + SIMD3<Float>(repeating: fine * 0.04), 1 - smoothstep(2.6, 3.0, d))
                    case "village", "castle", "meadow": c = mix(c, dirt * (0.9 + fine * 0.2), onPath * 0.75)
                    default: break
                    }
                    if setting == "city" && d > 3.0 && d < 5.5 { c = SIMD3<Float>(0.62, 0.62, 0.6) * (0.92 + fine * 0.12) }
                }
                heights[j * columns + i] = h
                colors[j * columns + i] = c
            }
        }
        return VideoTerrain(originX: scene.minX, originZ: scene.minZ, cell: cell, columns: columns, rows: rows, heights: heights, colors: colors)
    }

    // MARK: Scenery

    public static func place(_ name: String, _ parts: [ModelSpec.Part], at p: SIMD3<Float>, yaw: Float = 0, scale: Float = 1, outline: Bool = true) -> Placed3D {
        let m: RigMatrix = RigMatrix.translation(p).times(RigMatrix.rotation(axis: SIMD3(0, 1, 0), angle: yaw)).times(RigMatrix.scale(SIMD3(repeating: scale)))
        return Placed3D(name: name, parts: parts, transform: m, outline: outline)
    }

    public static func scenery(_ setting: String, scene: Scene3D, paths: [[SIMD2<Float>]], actionZ: Float, actionMinX: Float, actionMaxX: Float,
                        eyeZ: Float, leadHeight: Float = 1.5, night: Bool, seed: UInt64) -> [Placed3D] {
        var out: [Placed3D] = []
        let look: EnvironmentLook = scene.look
        let foliage: VColor = look.foliage
        func groundY(_ x: Float, _ z: Float) -> Float { scene.terrain?.height(x: x, z: z) ?? 0 }
        let choices: [(String, Float, VColor)] = scatterChoices(setting == "space" && scene.terrain != nil ? "moon" : setting, foliage: foliage)
        // Scatter in cells, rows further and further behind the action, kept off the paths
        // and out of the line between the camera and the characters.
        if !choices.isEmpty {
            // Rows scale with the lead: a cat's world is full of flowers close behind it, a
            // horse's has trees further back.
            let lead: Float = Swift.min(Swift.max(leadHeight, 0.15), 6)
            let cell: Float = Swift.min(Swift.max(lead * 2.2, 1.0), 4.5) * (setting == "forest" ? 0.75 : 1)
            let near: Float = Swift.max(lead * 1.6 + 0.6, 1.2)
            let spread: Float = Swift.min(Swift.max(lead * 0.9, 0.45), 1.6)
            let reach: Float = Swift.max(45, lead * 30)
            let x0: Int = Int(((actionMinX - reach) / cell).rounded(.down))
            let x1: Int = Int(((actionMaxX + reach) / cell).rounded(.up))
            let rowCount: Int = lead < 1 ? 13 : 9
            for ci in x0...Swift.max(x0, x1) {
                for row in 0..<rowCount {
                    let h1: Double = VideoRandom.hash(ci, row * 17 + 1, seed)
                    let density: Double = setting == "forest" ? 0.7 : (row < 2 ? 0.4 : 0.5)
                    if h1 > density { continue }
                    let pick: Int = Int(VideoRandom.hash(ci, row * 17 + 2, seed) * Double(choices.count)) % choices.count
                    let choice = choices[pick]
                    // Nothing towering right behind a small lead: big things stand further back,
                    // and fewer of them where the cells are small.
                    if row < 3 && choice.1 > lead * 3 + 1 { continue }
                    if choice.1 > cell * 1.5 && VideoRandom.hash(ci, row * 17 + 7, seed) > Double(cell * 1.5 / choice.1) { continue }
                    let jitter: Float = Float(VideoRandom.hash(ci, row * 17 + 3, seed))
                    let x: Float = (Float(ci) + Float(VideoRandom.hash(ci, row * 17 + 4, seed))) * cell
                    let z: Float = actionZ - near - Float(row) * Float(row) * spread * 1.6 - jitter * cell
                    let d: Float = distanceToPaths(SIMD2(x, z), paths)
                    if d < Swift.min(2.5, lead + 0.6) + choice.1 * 0.25 { continue }
                    // Not standing in the water.
                    if let level = scene.waterLevel, groundY(x, z) < level + 0.05 { continue }
                    // Keep the view to the characters clear: nothing tall in front of them.
                    if z > actionZ - 1 && x > actionMinX - 3 && x < actionMaxX + 3 { continue }
                    let size: Float = choice.1 * (0.75 + Float(VideoRandom.hash(ci, row * 17 + 5, seed)) * 0.5)
                    let parts: [ModelSpec.Part] = PropModels.parts(choice.0, size: size, color: choice.2, seed: UInt64(bitPattern: Int64(ci * 31 + row)), night: night)
                    let yaw: Float = Float(VideoRandom.hash(ci, row * 17 + 6, seed)) * 6.283
                    out.append(place(choice.0, parts, at: SIMD3(x, groundY(x, z), z), yaw: yaw))
                }
            }
        }
        let midX: Float = (actionMinX + actionMaxX) / 2
        switch setting {
        case "city":
            var x: Float = actionMinX - 60
            var k: Int = 0
            while x < actionMaxX + 60 {
                let w: Float = 7 + Float(VideoRandom.hash(k, 1, seed)) * 8
                let h: Float = 10 + Float(VideoRandom.hash(k, 2, seed)) * 34
                let depthRow: Float = Float(VideoRandom.hash(k, 3, seed)) * 10
                let z: Float = actionZ - 13 - depthRow - w * 0.4
                let parts: [ModelSpec.Part] = PropModels.building(width: w, height: h, depth: w * 0.8, seed: UInt64(k) &+ seed, night: night)
                out.append(place("building", parts, at: SIMD3(x + w / 2, 0, z), outline: false))
                // Street lamps along the pavement.
                if k % 2 == 0 {
                    out.append(place("lamp", PropModels.parts("lamp", size: 4.2, color: VColor(hex: "#3A3F4A"), seed: UInt64(k), night: night),
                                     at: SIMD3(x, 0, actionZ - 4.6)))
                }
                x += w + 1.5 + Float(VideoRandom.hash(k, 4, seed)) * 3
                k += 1
            }
        case "village":
            var x: Float = actionMinX - 40
            var k: Int = 0
            while x < actionMaxX + 40 {
                let z: Float = actionZ - 11 - Float(VideoRandom.hash(k, 7, seed)) * 6
                let size: Float = 4.5 + Float(VideoRandom.hash(k, 8, seed)) * 1.5
                out.append(place("house", PropModels.house(seed: seed &+ UInt64(k), night: night), at: SIMD3(x, groundY(x, z), z),
                                 yaw: (Float(VideoRandom.hash(k, 9, seed)) - 0.5) * 0.4, scale: size / 4.5))
                x += 11 + Float(VideoRandom.hash(k, 10, seed)) * 6
                k += 1
            }
        case "castle":
            let z: Float = actionZ - 62
            out.append(place("castle", PropModels.castle(night: night), at: SIMD3(midX, groundY(midX, z), z), scale: 0.65, outline: false))
        case "room":
            out += PropModels.room(minX: actionMinX - 30, maxX: actionMaxX + 30, wallZ: actionZ - 5, look: look, night: night, seed: seed)
        case "dungeon":
            out += PropModels.dungeon(minX: actionMinX - 30, maxX: actionMaxX + 30, wallZ: actionZ - 6, seed: seed)
        case "space":
            let planet: [ModelSpec.Part] = PropModels.parts("planet", size: 40, color: VColor(hex: "#C98A5C"), seed: seed, night: true)
            out.append(place("planet", planet, at: SIMD3(midX - 70, -10, actionZ - 160), outline: false))
            let moon: [ModelSpec.Part] = PropModels.parts("moonball", size: 9, color: VColor(hex: "#B8BCC6"), seed: seed, night: true)
            out.append(place("moon", moon, at: SIMD3(midX + 45, 22, actionZ - 110), outline: false))
        case "sky":
            for k in 0..<26 {
                let x: Float = actionMinX - 50 + Float(VideoRandom.hash(k, 11, seed)) * (actionMaxX - actionMinX + 100)
                let z: Float = actionZ - 6 - Float(VideoRandom.hash(k, 12, seed)) * 60
                let y: Float = -6 + Float(VideoRandom.hash(k, 13, seed)) * 14
                let s: Float = 3 + Float(VideoRandom.hash(k, 14, seed)) * 6
                out.append(place("cloud", PropModels.parts("cloud", size: s, color: .white, seed: UInt64(k), night: night), at: SIMD3(x, y, z), outline: false))
            }
        case "volcano":
            let z: Float = actionZ - 85
            out.append(place("lava glow", [ModelSpec.Part(name: "lava", shape: "cylinder", position: SIMD3(0, 0, 0), size: SIMD3(16, 0.5, 16),
                                                          color: "#FF6A1A", material: "emissive")],
                             at: SIMD3(midX, groundY(midX, z) + 0.5, z), outline: false))
        default:
            break
        }
        return out
    }

    /// What grows or lies around in each place (kind, height in metres, colour): the same
    /// choices as the 2D styles so a story keeps its look when the style changes.
    public static func scatterChoices(_ setting: String, foliage: VColor) -> [(String, Float, VColor)] {
        switch setting {
        case "forest": return [("tree", 6, foliage), ("pine", 7, foliage), ("bush", 0.9, foliage), ("mushroom", 0.35, VColor(hex: "#E8413B")), ("rock", 0.6, VColor(hex: "#A0A4AC"))]
        case "meadow", "village", "castle", "road", "lake": return [("flower", 0.4, VColor(hex: "#FF8FB1")), ("flower", 0.4, VColor(hex: "#FFD84D")), ("bush", 0.9, foliage), ("tuft", 0.3, foliage), ("tree", 5, foliage)]
        case "mountains": return [("pine", 6, foliage), ("rock", 0.9, VColor(hex: "#9A9EA6")), ("tuft", 0.3, foliage)]
        case "beach": return [("palm", 5, VColor(hex: "#3E9A4A")), ("shell", 0.15, VColor(hex: "#F6C7B6")), ("rock", 0.5, VColor(hex: "#B0A69A"))]
        case "desert": return [("cactus", 2.2, VColor(hex: "#5E9E4A")), ("rock", 0.8, VColor(hex: "#C9945E"))]
        case "mars": return [("rock", 1.0, VColor(hex: "#9C4A2A")), ("rock", 0.6, VColor(hex: "#7E3A22"))]
        case "snow": return [("snowpine", 6, VColor(hex: "#2F5E45")), ("snowpine", 5, VColor(hex: "#2F5E45")), ("rock", 0.6, VColor(hex: "#C9D2DC")),
                             ("rock", 0.4, VColor(hex: "#B8C4D0")), ("snowman", 1.5, .white)]
        case "moon": return [("rock", 0.8, VColor(hex: "#8E8E92"))]
        case "volcano": return [("rock", 1.2, VColor(hex: "#3A3036"))]
        case "underwater": return [("seaweed", 2.0, VColor(hex: "#3E9A6A")), ("coral", 0.9, VColor(hex: "#FF7F6B")), ("rock", 0.8, VColor(hex: "#5E7A86")), ("coral", 0.7, VColor(hex: "#F2C14E"))]
        case "city": return [("tree", 4, foliage), ("bush", 0.8, foliage)]
        case "dungeon": return [("barrel", 0.9, VColor(hex: "#8B5A3C")), ("crate", 0.8, VColor(hex: "#A8784E")), ("rock", 0.5, VColor(hex: "#6E6878"))]
        case "room": return []
        case "space", "sky", "ocean": return []
        default: return [("tuft", 0.3, foliage), ("bush", 0.9, foliage), ("flower", 0.4, VColor(hex: "#FF8FB1"))]
        }
    }
}

/// Scenery models built from primitive parts (feet at y = 0, about `size` metres tall).
public enum PropModels {
    public static func hex(_ c: VColor) -> String { c.hexString }

    public static func parts(_ kind: String, size: Float, color: VColor, seed: UInt64, night: Bool) -> [ModelSpec.Part] {
        var k = RigBuilder(main: hex(color), accent: hex(color), unit: size)
        var rng = VideoRandom(seed &+ 991)
        let main: String = hex(color)
        let dark: String = hex(color.scaled(0.75))
        let light: String = hex(color.mixed(.white, 0.25))
        let trunk: String = "#7A5236"
        switch kind {
        case "tree":
            k.add("trunk", "cylinder", SIMD3(0, 0.22, 0), SIMD3(0.09, 0.44, 0.09), color: trunk, material: "wood")
            k.add("crown", "sphere", SIMD3(0, 0.62, 0), SIMD3(0.62, 0.55, 0.62), color: main)
            k.add("crown", "sphere", SIMD3(0.14, 0.5, 0.12), SIMD3(0.42, 0.38, 0.42), color: dark)
            k.add("crown", "sphere", SIMD3(-0.14, 0.78, -0.08), SIMD3(0.4, 0.36, 0.4), color: light)
        case "pine", "snowpine":
            k.add("trunk", "cylinder", SIMD3(0, 0.1, 0), SIMD3(0.07, 0.2, 0.07), color: trunk, material: "wood")
            for i in 0..<3 {
                let y: Float = 0.3 + Float(i) * 0.22
                let w: Float = 0.5 - Float(i) * 0.12
                k.add("needles", "cone", SIMD3(0, y, 0), SIMD3(w, 0.36, w), color: i == 1 ? dark : main)
                if kind == "snowpine" {
                    k.add("snow", "cone", SIMD3(0, y + 0.1, 0), SIMD3(w * 0.62, 0.17, w * 0.62), color: "#F4F8FC")
                }
            }
        case "bush":
            k.add("leaves", "sphere", SIMD3(0, 0.42, 0), SIMD3(0.9, 0.8, 0.85), color: main)
            k.add("leaves", "sphere", SIMD3(0.35, 0.32, 0.1), SIMD3(0.6, 0.6, 0.6), color: dark)
            k.add("leaves", "sphere", SIMD3(-0.32, 0.3, -0.05), SIMD3(0.55, 0.55, 0.55), color: light)
        case "flower":
            k.add("stem", "cylinder", SIMD3(0, 0.4, 0), SIMD3(0.04, 0.8, 0.04), color: "#3E8A3C")
            k.add("leaf", "sphere", SIMD3(0.06, 0.3, 0), SIMD3(0.16, 0.04, 0.08), rot: SIMD3(0, 0, 25), color: "#4CAF50")
            for i in 0..<5 {
                let a: Float = Float(i) / 5 * 2 * Float.pi
                k.add("petal", "sphere", SIMD3(cosf(a) * 0.1, 0.86, sinf(a) * 0.1), SIMD3(0.14, 0.05, 0.14), color: main)
            }
            k.add("centre", "sphere", SIMD3(0, 0.87, 0), SIMD3(0.1, 0.07, 0.1), color: "#F2C14E")
        case "tuft":
            for i in 0..<4 {
                let a: Float = Float(i) * 1.7
                k.add("blade", "cone", SIMD3(cosf(a) * 0.12, 0.5, sinf(a) * 0.12), SIMD3(0.1, 1.0, 0.05), rot: SIMD3(sinf(a) * 14, 0, cosf(a) * 14),
                      color: i % 2 == 0 ? main : dark)
            }
        case "rock":
            let r1: Float = Float(rng.range(-25, 25))
            k.add("rock", "roundedCube", SIMD3(0, 0.45, 0), SIMD3(1.3, 0.95, 1.05), rot: SIMD3(r1, Float(rng.range(0, 90)), r1 * 0.5), color: main,
                  material: "stone", param: 0.45)
            k.add("rock", "roundedCube", SIMD3(0.55, 0.25, 0.3), SIMD3(0.6, 0.5, 0.55), rot: SIMD3(-r1, 20, 10), color: dark, material: "stone", param: 0.4)
        case "mushroom":
            k.add("stem", "cylinder", SIMD3(0, 0.3, 0), SIMD3(0.25, 0.6, 0.25), color: "#F4EBDD")
            k.add("cap", "hemisphere", SIMD3(0, 0.75, 0), SIMD3(0.9, 0.5, 0.9), color: main)
            for i in 0..<4 {
                let a: Float = Float(i) * 1.6
                k.add("spot", "sphere", SIMD3(cosf(a) * 0.25, 0.88, sinf(a) * 0.25), SIMD3(0.14, 0.06, 0.14), color: "#FFFFFF")
            }
        case "palm":
            var p = SIMD3<Float>(0, 0, 0)
            for i in 0..<5 {
                let next = SIMD3<Float>(Float(i + 1) * 0.04, Float(i + 1) * 0.17, 0)
                k.limb("trunk", from: p, to: next, thickness: 0.07 - Float(i) * 0.006, color: "#9A7650", joint: "body")
                p = next
            }
            for i in 0..<6 {
                let a: Float = Float(i) / 6 * 2 * Float.pi
                let tip = SIMD3<Float>(p.x + cosf(a) * 0.42, p.y - 0.12, sinf(a) * 0.42)
                k.add("frond", "sphere", (p + tip) * 0.5, SIMD3(0.46, 0.04, 0.12), rot: SIMD3(0, -a * 180 / Float.pi, -14), color: i % 2 == 0 ? main : dark)
            }
            k.add("coconut", "sphere", p + SIMD3(0.03, -0.05, 0.03), SIMD3(0.07, 0.07, 0.07), color: "#6B4A2E")
        case "shell":
            k.add("shell", "hemisphere", SIMD3(0, 0.5, 0), SIMD3(1.6, 1.0, 1.3), color: main)
        case "cactus":
            k.add("trunk", "capsule", SIMD3(0, 0.5, 0), SIMD3(0.24, 1.0, 0.24), color: main)
            k.add("arm", "capsule", SIMD3(0.2, 0.55, 0), SIMD3(0.14, 0.3, 0.14), color: main)
            k.add("arm", "capsule", SIMD3(0.12, 0.45, 0), SIMD3(0.12, 0.12, 0.3), rot: SIMD3(0, 0, 90), color: main)
            k.add("arm", "capsule", SIMD3(-0.18, 0.7, 0), SIMD3(0.12, 0.26, 0.12), color: dark)
            k.add("arm", "capsule", SIMD3(-0.1, 0.62, 0), SIMD3(0.11, 0.1, 0.24), rot: SIMD3(0, 0, 90), color: dark)
        case "snowman":
            k.add("base", "sphere", SIMD3(0, 0.25, 0), SIMD3(0.5, 0.48, 0.5), color: "#F6F8FC")
            k.add("middle", "sphere", SIMD3(0, 0.6, 0), SIMD3(0.36, 0.34, 0.36), color: "#F6F8FC")
            k.add("head", "sphere", SIMD3(0, 0.86, 0), SIMD3(0.25, 0.24, 0.25), color: "#F6F8FC")
            k.add("nose", "cone", SIMD3(0.15, 0.86, 0), SIMD3(0.04, 0.12, 0.04), rot: SIMD3(0, 0, -90), color: "#F28C28")
            k.add("hat", "cylinder", SIMD3(0, 1.0, 0), SIMD3(0.18, 0.14, 0.18), color: "#26262B")
            k.add("hat brim", "cylinder", SIMD3(0, 0.94, 0), SIMD3(0.28, 0.02, 0.28), color: "#26262B")
            k.eyes(head: SIMD3(0, 0.88, 0), r: 0.12, spread: 0.45, size: 0.25, joint: "body")
        case "seaweed":
            var p = SIMD3<Float>(0, 0, 0)
            for i in 0..<6 {
                let sway: Float = sinf(Float(i) * 1.1 + Float(seed % 7)) * 0.06
                let next = SIMD3<Float>(sway, Float(i + 1) * 0.165, sway * 0.5)
                k.limb("frond", from: p, to: next, thickness: 0.06, color: i % 2 == 0 ? main : dark, joint: "body")
                p = next
            }
        case "coral":
            k.add("base", "sphere", SIMD3(0, 0.12, 0), SIMD3(0.5, 0.24, 0.5), color: dark)
            for i in 0..<5 {
                let a: Float = Float(i) * 1.26
                let tip = SIMD3<Float>(cosf(a) * 0.3, 0.75 + Float(i % 2) * 0.2, sinf(a) * 0.3)
                k.limb("branch", from: SIMD3(0, 0.15, 0), to: tip, thickness: 0.1, color: main, joint: "body")
                k.add("tip", "sphere", tip, SIMD3(0.14, 0.14, 0.14), color: light)
            }
        case "lamp":
            k.add("pole", "cylinder", SIMD3(0, 0.5, 0), SIMD3(0.035, 1.0, 0.035), color: main, material: "metal")
            k.add("arm", "cylinder", SIMD3(0.1, 0.98, 0), SIMD3(0.02, 0.2, 0.02), rot: SIMD3(0, 0, 90), color: main, material: "metal")
            k.add("light", "sphere", SIMD3(0.19, 0.95, 0), SIMD3(0.09, 0.07, 0.09), color: night ? "#FFE4A0" : "#F4F2E8", material: night ? "emissive" : "glass")
            k.add("base", "cylinder", SIMD3(0, 0.03, 0), SIMD3(0.08, 0.06, 0.08), color: main, material: "metal")
        case "barrel":
            k.add("barrel", "cylinder", SIMD3(0, 0.5, 0), SIMD3(0.7, 1.0, 0.7), color: main, material: "wood")
            k.add("hoop", "torus", SIMD3(0, 0.2, 0), SIMD3(0.72, 0.05, 0.72), color: "#4B4E55", material: "metal")
            k.add("hoop", "torus", SIMD3(0, 0.8, 0), SIMD3(0.72, 0.05, 0.72), color: "#4B4E55", material: "metal")
        case "crate":
            k.add("crate", "cube", SIMD3(0, 0.5, 0), SIMD3(1, 1, 1), color: main, material: "wood")
            k.add("plank", "cube", SIMD3(0, 0.5, 0.505), SIMD3(1.0, 0.12, 0.02), rot: SIMD3(0, 0, 45), color: dark, material: "wood")
            k.add("plank", "cube", SIMD3(0, 0.5, -0.505), SIMD3(1.0, 0.12, 0.02), rot: SIMD3(0, 0, -45), color: dark, material: "wood")
        case "cloud":
            k.add("puff", "sphere", SIMD3(0, 0.5, 0), SIMD3(1.2, 0.7, 0.8), color: main, material: "matte")
            k.add("puff", "sphere", SIMD3(0.45, 0.42, 0.1), SIMD3(0.8, 0.55, 0.6), color: main, material: "matte")
            k.add("puff", "sphere", SIMD3(-0.45, 0.45, -0.05), SIMD3(0.75, 0.5, 0.6), color: main, material: "matte")
            k.add("puff", "sphere", SIMD3(0.1, 0.75, 0), SIMD3(0.6, 0.45, 0.5), color: main, material: "matte")
        case "planet":
            k.add("planet", "sphere", SIMD3(0, 0.5, 0), SIMD3(1, 1, 1), color: main)
            k.add("band", "torus", SIMD3(0, 0.55, 0), SIMD3(1.004, 0.12, 1.004), color: hex(color.scaled(0.8)))
            k.add("ring", "torus", SIMD3(0, 0.5, 0), SIMD3(1.8, 0.02, 1.8), rot: SIMD3(16, 0, 10), color: "#E8D3A8")
        case "moonball":
            k.add("moon", "sphere", SIMD3(0, 0.5, 0), SIMD3(1, 1, 1), color: main, material: "stone")
            for i in 0..<5 {
                let a: Float = Float(i) * 1.3
                k.add("crater", "sphere", SIMD3(cosf(a) * 0.38, 0.5 + sinf(a * 1.7) * 0.25, sinf(a) * 0.38 + 0.12), SIMD3(0.16, 0.16, 0.16),
                      color: hex(color.scaled(0.78)), material: "stone")
            }
        case "plant":
            k.add("pot", "frustum", SIMD3(0, 0.15, 0), SIMD3(0.4, 0.3, 0.4), color: "#C8673E", param: 1.3)
            for i in 0..<5 {
                let a: Float = Float(i) * 1.25
                k.add("leaf", "sphere", SIMD3(cosf(a) * 0.15, 0.55, sinf(a) * 0.15), SIMD3(0.32, 0.5, 0.18), rot: SIMD3(0, -a * 57, cosf(a) * 25), color: main)
            }
        case "ball":
            k.add("ball", "sphere", SIMD3(0, 0.5, 0), SIMD3(1, 1, 1), color: main)
            k.add("stripe", "torus", SIMD3(0, 0.5, 0), SIMD3(1.01, 0.14, 1.01), rot: SIMD3(90, 0, 0), color: "#FFFFFF")
        default:
            k.add(kind, "sphere", SIMD3(0, 0.5, 0), SIMD3(1, 1, 1), color: main)
        }
        return k.parts
    }

    /// A town building with rows of windows (lit at night).
    public static func building(width w: Float, height h: Float, depth d: Float, seed: UInt64, night: Bool) -> [ModelSpec.Part] {
        var rng = VideoRandom(seed)
        let tones: [String] = ["#B8BCC6", "#C9B79C", "#9AA7B8", "#D8D2C4", "#8E96A3", "#C48E72"]
        let wall: String = rng.pick(tones)
        var parts: [ModelSpec.Part] = []
        parts.append(ModelSpec.Part(name: "wall", shape: "cube", position: SIMD3(0, h / 2, 0), size: SIMD3(w, h, d), color: wall, material: "stone"))
        parts.append(ModelSpec.Part(name: "roof", shape: "cube", position: SIMD3(0, h + 0.2, 0), size: SIMD3(w + 0.3, 0.4, d + 0.3), color: "#5A5F6A"))
        let floors: Int = Swift.max(Int(h / 3.2), 1)
        let cols: Int = Swift.max(Int(w / 2.2), 1)
        let litChance: Double = night ? 0.55 : 0
        for f in 0..<floors {
            for c in 0..<cols {
                let x: Float = -w / 2 + (Float(c) + 0.5) * w / Float(cols)
                let y: Float = 1.6 + Float(f) * 3.2
                if y + 0.8 > h { continue }
                let lit: Bool = rng.chance(litChance)
                parts.append(ModelSpec.Part(name: "window", shape: "cube", position: SIMD3(x, y, d / 2 + 0.03), size: SIMD3(1.1, 1.5, 0.06),
                                            color: lit ? "#FFD98A" : (night ? "#2A3348" : "#7FA8CC"), material: lit ? "emissive" : "glass"))
            }
        }
        parts.append(ModelSpec.Part(name: "door", shape: "cube", position: SIMD3(0, 1.1, d / 2 + 0.04), size: SIMD3(1.4, 2.2, 0.08), color: "#4A3A30"))
        return parts
    }

    /// A cottage: walls, a pitched roof, a door, windows and a chimney (faces +z).
    public static func house(seed: UInt64, night: Bool) -> [ModelSpec.Part] {
        var rng = VideoRandom(seed &+ 3)
        let walls: String = rng.pick(["#F2E6CF", "#E8D3B0", "#F4F0E6", "#E9C9A8", "#D8E2EA"])
        let roof: String = rng.pick(["#B2473A", "#8C3B2E", "#4A5A78", "#6B4A33", "#3E6B4A"])
        let glass: String = night ? "#FFD27A" : "#9FD0EE"
        let glassMat: String = night ? "emissive" : "glass"
        var p: [ModelSpec.Part] = []
        p.append(ModelSpec.Part(name: "walls", shape: "cube", position: SIMD3(0, 1.3, 0), size: SIMD3(4.4, 2.6, 3.6), color: walls, material: "stone"))
        // A triangular prism roof: its triangle is in x-z, so stand it up by turning about x.
        p.append(ModelSpec.Part(name: "roof", shape: "prism", position: SIMD3(0, 3.35, 0), size: SIMD3(5.0, 4.0, 1.7), rotation: SIMD3(90, 0, 0),
                                color: roof, param: 3))
        p.append(ModelSpec.Part(name: "door", shape: "cube", position: SIMD3(0.6, 0.85, 1.82), size: SIMD3(0.8, 1.7, 0.06), color: "#6B4A33", material: "wood"))
        p.append(ModelSpec.Part(name: "window", shape: "cube", position: SIMD3(-1.1, 1.55, 1.82), size: SIMD3(0.9, 0.8, 0.06), color: glass, material: glassMat))
        p.append(ModelSpec.Part(name: "chimney", shape: "cube", position: SIMD3(-1.3, 4.0, -0.5), size: SIMD3(0.45, 1.2, 0.45), color: "#8C5A44", material: "stone"))
        return p
    }

    /// A storybook castle: curtain wall, corner towers with cone roofs, a keep and a gate.
    public static func castle(night: Bool) -> [ModelSpec.Part] {
        var p: [ModelSpec.Part] = []
        let stone: String = "#B7B2A8"
        let roof: String = "#3E5C9A"
        p.append(ModelSpec.Part(name: "wall", shape: "cube", position: SIMD3(0, 3.5, 0), size: SIMD3(22, 7, 1.6), color: stone, material: "stone"))
        for i in 0..<9 {
            let x: Float = -10 + Float(i) * 2.5
            p.append(ModelSpec.Part(name: "merlon", shape: "cube", position: SIMD3(x, 7.4, 0), size: SIMD3(1.2, 0.8, 1.6), color: stone, material: "stone"))
        }
        for x in [Float(-11.5), 11.5] {
            p.append(ModelSpec.Part(name: "tower", shape: "cylinder", position: SIMD3(x, 5.5, 0), size: SIMD3(4, 11, 4), color: stone, material: "stone"))
            p.append(ModelSpec.Part(name: "tower roof", shape: "cone", position: SIMD3(x, 13.2, 0), size: SIMD3(4.8, 4.4, 4.8), color: roof))
        }
        p.append(ModelSpec.Part(name: "keep", shape: "cube", position: SIMD3(0, 7, -4), size: SIMD3(8, 14, 6), color: "#C4BFB4", material: "stone"))
        for x in [Float(-3.6), 3.6] {
            p.append(ModelSpec.Part(name: "keep tower", shape: "cylinder", position: SIMD3(x, 9.5, -1.5), size: SIMD3(2.4, 19, 2.4), color: "#C4BFB4", material: "stone"))
            p.append(ModelSpec.Part(name: "keep roof", shape: "cone", position: SIMD3(x, 20.5, -1.5), size: SIMD3(3, 3.4, 3), color: roof))
        }
        p.append(ModelSpec.Part(name: "gate", shape: "cube", position: SIMD3(0, 2, 0.82), size: SIMD3(3, 4, 0.1), color: "#4A3426", material: "wood"))
        p.append(ModelSpec.Part(name: "flag", shape: "cube", position: SIMD3(-3.0, 23.2, -1.5), size: SIMD3(1.2, 0.7, 0.04), color: "#E04050"))
        p.append(ModelSpec.Part(name: "flag pole", shape: "cylinder", position: SIMD3(-3.6, 22.6, -1.5), size: SIMD3(0.08, 1.8, 0.08), color: "#4B4E55"))
        let glass: String = night ? "#FFD27A" : "#2A3348"
        for y in [Float(9), 12] {
            for x in [Float(-1.8), 1.8] {
                p.append(ModelSpec.Part(name: "window", shape: "cube", position: SIMD3(x, y, -0.95), size: SIMD3(0.8, 1.4, 0.08), color: glass,
                                        material: night ? "emissive" : "glass"))
            }
        }
        return p
    }

    /// The back wall, floor details and furniture of a room.
    public static func room(minX: Float, maxX: Float, wallZ: Float, look: EnvironmentLook, night: Bool, seed: UInt64) -> [Placed3D] {
        var out: [Placed3D] = []
        let width: Float = maxX - minX
        let midX: Float = (minX + maxX) / 2
        let wall: [ModelSpec.Part] = [
            ModelSpec.Part(name: "wall", shape: "cube", position: SIMD3(0, 2.0, 0), size: SIMD3(width, 4.0, 0.2), color: hex(look.skyHorizon), material: "matte"),
            ModelSpec.Part(name: "skirting", shape: "cube", position: SIMD3(0, 0.08, 0.12), size: SIMD3(width, 0.16, 0.06), color: "#F4F0E6"),
        ]
        out.append(VideoScene3D.place("wall", wall, at: SIMD3(midX, 0, wallZ), outline: false))
        var x: Float = minX + 3
        var k: Int = 0
        while x < maxX - 3 {
            let kind: Int = Int(VideoRandom.hash(k, 3, seed) * 4)
            var parts: [ModelSpec.Part] = []
            switch kind {
            case 0:
                // A window with the sky outside.
                let sky: String = night ? "#1B2A4A" : "#9FD0EE"
                parts.append(ModelSpec.Part(name: "frame", shape: "cube", position: SIMD3(0, 2.1, 0.12), size: SIMD3(1.7, 1.5, 0.08), color: "#F4F0E6"))
                parts.append(ModelSpec.Part(name: "glass", shape: "cube", position: SIMD3(0, 2.1, 0.17), size: SIMD3(1.5, 1.3, 0.04), color: sky, material: "emissive"))
                parts.append(ModelSpec.Part(name: "bar", shape: "cube", position: SIMD3(0, 2.1, 0.2), size: SIMD3(0.06, 1.3, 0.04), color: "#F4F0E6"))
            case 1:
                // A bookshelf.
                parts.append(ModelSpec.Part(name: "shelf", shape: "cube", position: SIMD3(0, 1.0, 0.35), size: SIMD3(1.4, 2.0, 0.5), color: "#8B5A3C", material: "wood"))
                for s in 0..<3 {
                    for b in 0..<5 {
                        let colours: [String] = ["#E8413B", "#3A78E0", "#F2C14E", "#4CAF50", "#8E5BD6"]
                        parts.append(ModelSpec.Part(name: "book", shape: "cube", position: SIMD3(-0.5 + Float(b) * 0.24, 0.4 + Float(s) * 0.6, 0.58),
                                                    size: SIMD3(0.18, 0.42, 0.06), color: colours[(b + s) % 5]))
                    }
                }
            case 2:
                // A sofa.
                parts.append(ModelSpec.Part(name: "seat", shape: "roundedCube", position: SIMD3(0, 0.3, 0.7), size: SIMD3(2.2, 0.45, 0.9), color: "#5E7FB8", param: 0.3))
                parts.append(ModelSpec.Part(name: "back", shape: "roundedCube", position: SIMD3(0, 0.75, 0.32), size: SIMD3(2.2, 0.8, 0.3), color: "#5E7FB8", param: 0.3))
                parts.append(ModelSpec.Part(name: "arm", shape: "roundedCube", position: SIMD3(-1.1, 0.5, 0.7), size: SIMD3(0.25, 0.6, 0.9), color: "#4E6FA8", param: 0.4))
                parts.append(ModelSpec.Part(name: "arm", shape: "roundedCube", position: SIMD3(1.1, 0.5, 0.7), size: SIMD3(0.25, 0.6, 0.9), color: "#4E6FA8", param: 0.4))
            default:
                // A picture and a plant.
                parts.append(ModelSpec.Part(name: "frame", shape: "cube", position: SIMD3(0, 2.2, 0.12), size: SIMD3(1.0, 0.75, 0.05), color: "#C9A227"))
                parts.append(ModelSpec.Part(name: "picture", shape: "cube", position: SIMD3(0, 2.2, 0.15), size: SIMD3(0.85, 0.6, 0.03), color: "#6FB7D9"))
                parts += PropModels.parts(from: "plant", size: 0.9, x: 0.9, z: 0.4)
            }
            out.append(VideoScene3D.place("furniture", parts, at: SIMD3(x, 0, wallZ), outline: true))
            x += 3.4 + Float(VideoRandom.hash(k, 4, seed)) * 2.5
            k += 1
        }
        // A rug in front of the wall.
        out.append(VideoScene3D.place("rug", [ModelSpec.Part(name: "rug", shape: "cylinder", position: SIMD3(0, 0.01, 0), size: SIMD3(4, 0.02, 2.6), color: "#C2554A")],
                                      at: SIMD3(midX, 0, wallZ + 3.2), outline: false))
        return out
    }

    /// Plant parts offset inside another model.
    public static func parts(from kind: String, size: Float, x: Float, z: Float) -> [ModelSpec.Part] {
        parts(kind, size: size, color: VColor(hex: "#5E9E5A"), seed: 1, night: false).map { p in
            var q = p
            q.position = p.position + SIMD3(x, 0, z)
            return q
        }
    }

    /// Stone walls, pillars and torches of a dungeon.
    public static func dungeon(minX: Float, maxX: Float, wallZ: Float, seed: UInt64) -> [Placed3D] {
        var out: [Placed3D] = []
        let width: Float = maxX - minX
        let midX: Float = (minX + maxX) / 2
        var wall: [ModelSpec.Part] = [ModelSpec.Part(name: "wall", shape: "cube", position: SIMD3(0, 3, -0.2), size: SIMD3(width, 6, 0.4), color: "#3F3B46", material: "stone")]
        // Blocks in courses.
        let course: Float = 0.75
        var row: Int = 0
        var y: Float = course / 2
        while y < 6 {
            var x: Float = -width / 2 + (row % 2 == 0 ? 0 : 0.7)
            var i: Int = 0
            while x < width / 2 {
                let tone: Double = VideoRandom.hash(i, row, seed)
                let colour: String = tone < 0.33 ? "#5A5562" : (tone < 0.66 ? "#4E4A57" : "#625D6B")
                wall.append(ModelSpec.Part(name: "block", shape: "roundedCube", position: SIMD3(x + 0.7, y, 0.02), size: SIMD3(1.32, course - 0.06, 0.18),
                                           color: colour, material: "stone", param: 0.15))
                x += 1.4
                i += 1
            }
            y += course
            row += 1
        }
        out.append(VideoScene3D.place("wall", wall, at: SIMD3(midX, 0, wallZ), outline: false))
        var x: Float = minX + 2
        var k: Int = 0
        while x < maxX {
            let pillar: [ModelSpec.Part] = [
                ModelSpec.Part(name: "pillar", shape: "cylinder", position: SIMD3(0, 2.8, 0), size: SIMD3(0.9, 5.6, 0.9), color: "#57525E", material: "stone"),
                ModelSpec.Part(name: "capital", shape: "cube", position: SIMD3(0, 5.65, 0), size: SIMD3(1.2, 0.3, 1.2), color: "#4A4652", material: "stone"),
                ModelSpec.Part(name: "base", shape: "cube", position: SIMD3(0, 0.15, 0), size: SIMD3(1.2, 0.3, 1.2), color: "#4A4652", material: "stone"),
            ]
            out.append(VideoScene3D.place("pillar", pillar, at: SIMD3(x, 0, wallZ + 1.2), outline: true))
            if k % 2 == 0 {
                let torch: [ModelSpec.Part] = [
                    ModelSpec.Part(name: "bracket", shape: "cylinder", position: SIMD3(0, 2.6, 0.15), size: SIMD3(0.08, 0.6, 0.08), rotation: SIMD3(25, 0, 0), color: "#3A3036", material: "metal"),
                    ModelSpec.Part(name: "flame", shape: "sphere", position: SIMD3(0, 3.0, 0.32), size: SIMD3(0.24, 0.36, 0.24), color: "#FFB040", material: "emissive"),
                    ModelSpec.Part(name: "flame core", shape: "sphere", position: SIMD3(0, 2.95, 0.33), size: SIMD3(0.12, 0.2, 0.12), color: "#FFF2B0", material: "emissive"),
                ]
                out.append(VideoScene3D.place("torch", torch, at: SIMD3(x + 3, 0, wallZ + 0.05), outline: false))
            }
            x += 6
            k += 1
        }
        return out
    }
}
