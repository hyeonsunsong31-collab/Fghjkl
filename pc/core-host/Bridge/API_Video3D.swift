import Foundation

// MARK: - The 3D styles on the GPU (Video/SceneKitVideoRenderer.swift and VideoCompositor's 3D parts)
//
// On the iPad, SceneKit drew the sets, jointed characters and pixel sprites of the 3D styles, and the
// compositor painted the CPU renderer's sky behind them, then the camera finish, the effects, the fade
// and the text. On the PC, three.js on the RTX draws what SceneKit drew. Everything the frame is made
// of comes from here, from the original Core exactly as SceneKitVideoRenderer asked for it: the set of
// each shot (terrain, water, scenery merged per part, lights, fog), the camera, every part's transform,
// the sprites, the sky (at 128 px, before exposure: the page meters the GPU's picture as SceneKit's
// renderer did and exposes the sky to match), the stars, sun and moon, the effects' particles placed
// on screen, and where the lead stands for the miniature blur.

extension HostState {
    struct GpuMeshDTO: Codable { var key: String; var positions: Blob; var normals: Blob; var indices: Blob }
    struct GpuPartDTO: Codable { var mesh: String; var color: String; var finish: Int }
    struct GpuPropDTO: Codable {
        var mesh: String
        /// The part's whole world transform (prop × part), column major.
        var matrix: [Float]
        var color: String
        var finish: Int
        /// Ink outline width in metres (toon style), 0 for none.
        var outline: Float
    }
    struct GpuWaterDTO: Codable { var level: Float; var color: [Double]; var reflectivity: Double }
    struct GpuShotDTO: Codable {
        var index: Int
        /// The brightness the exposure meter brings the picture to.
        var meterTarget: Float
        var lightExposure: Float
        var linear: Bool
        var toon: Bool
        var fogColor: [Double]?
        var fogEnd: Float?
        var sunColor: [Double]
        /// Towards the sun (the light shines the other way).
        var toSun: [Float]
        var shadowAlpha: Double
        var ambientColor: [Double]
        var fillColor: [Double]
        var sunK: Float
        var ambK: Float
        var terrain: String?
        /// The terrain's colour at every vertex, as linear light (SceneKit took them so).
        var terrainColors: Blob?
        var water: GpuWaterDTO?
        var props: [GpuPropDTO]
    }
    struct GpuRigDTO: Codable {
        var id: Int
        /// The rig's parts, the first time the actor appears in a shot.
        var parts: [GpuPartDTO]?
        var outline: Float
        /// Each part's transform, 16 floats each (column major).
        var transforms: Blob
    }
    struct GpuSpriteDTO: Codable {
        var id: Int
        var key: String
        /// RGBA, the first time the drawing is used.
        var image: Blob?
        var width: Int
        var height: Int
        var rows: Int
        /// Feet position (with the bob) and the character's height in metres.
        var position: [Float]
        var heightM: Float
    }
    struct GpuParticleDTO: Codable {
        var x: Float; var y: Float; var r: Float
        var color: [Double]
        var alpha: Double
        /// Screen particles are flat discs; the others glow out to their edge.
        var solid: Bool
        var additive: Bool
    }
    struct GpuSkyDTO: Codable {
        var width: Int
        var height: Int
        /// Linear light, three floats a pixel, before exposure.
        var rgb: Blob
        var linear: Bool
        /// x, y, size, alpha for every star in view (frame pixels).
        var stars: Blob
        /// x, y, radius, r, g, b.
        var sun: [Float]?
        /// x, y, radius.
        var moon: [Float]?
    }
    struct GpuFrameDTO: Codable {
        var shot: GpuShotDTO?
        var meshes: [GpuMeshDTO]
        /// eye x, y, z, target x, y, z, vertical field of view (degrees), near plane.
        var camera: [Float]
        var rigs: [GpuRigDTO]
        var sprites: [GpuSpriteDTO]
        var tint: [Float]
        var sky: GpuSkyDTO
        var particles: [GpuParticleDTO]
        /// Where the lead stands on screen (0 top … 1 bottom), for the miniature blur.
        var focusY: Double
        var look: [Float]
    }

    /// One video's 3D state in this process: the shot's set, the rigs, and what the page already has.
    final class Video3DState: @unchecked Sendable {
        let plan: VideoPlan
        let style: VideoBrief.Style
        let look: Look3D
        var shotIndex: Int = -1
        var set3D: Scene3D?
        var light: Light3D?
        var rigs: [Int: VideoRig] = [:]
        var rigsSent: Set<Int> = []
        var meshesSent: Set<String> = []
        var spritesSent: Set<String> = []
        let spriteBoard = SpriteBoard()

        init(plan: VideoPlan) {
            self.plan = plan
            style = plan.style
            look = Look3D.forStyle(plan.style)
        }

        // MARK: Meshes

        static func meshKey(_ part: ModelSpec.Part) -> String {
            "\(part.shape)|\(part.size.x)|\(part.size.y)|\(part.size.z)|\(part.param)"
        }

        /// A core mesh for the GPU, its triangles wound counter-clockwise around their normals
        /// (SceneKitVideoRenderer.geometry: back faces and outline hulls cull correctly).
        static func gpuMesh(_ key: String, _ m: MeshData) -> GpuMeshDTO {
            var normals: [SIMD3<Float>] = m.normals
            if normals.count != m.positions.count { normals = [SIMD3<Float>](repeating: SIMD3<Float>(0, 1, 0), count: m.positions.count) }
            var indices: [UInt32] = m.indices
            var agreement: Float = 0
            var t: Int = 0
            while t + 2 < indices.count {
                let ia: Int = Int(indices[t])
                let ib: Int = Int(indices[t + 1])
                let ic: Int = Int(indices[t + 2])
                if ia < m.positions.count && ib < m.positions.count && ic < m.positions.count {
                    let a: SIMD3<Float> = m.positions[ia]
                    let b: SIMD3<Float> = m.positions[ib]
                    let c: SIMD3<Float> = m.positions[ic]
                    let face: SIMD3<Float> = RigMatrix.cross(b - a, c - a)
                    let n: SIMD3<Float> = normals[ia] + normals[ib] + normals[ic]
                    agreement += face.x * n.x + face.y * n.y + face.z * n.z
                }
                t += 3
            }
            if agreement < 0 {
                var k: Int = 0
                while k + 2 < indices.count {
                    indices.swapAt(k + 1, k + 2)
                    k += 3
                }
            }
            var p: [Float] = []
            p.reserveCapacity(m.positions.count * 3)
            for v in m.positions { p.append(v.x); p.append(v.y); p.append(v.z) }
            var n: [Float] = []
            n.reserveCapacity(normals.count * 3)
            for v in normals { n.append(v.x); n.append(v.y); n.append(v.z) }
            return GpuMeshDTO(key: key, positions: Blob(floats: p), normals: Blob(floats: n), indices: Blob(uint32s: indices))
        }

        private func need(_ part: ModelSpec.Part, _ out: inout [GpuMeshDTO]) -> String {
            let key: String = Self.meshKey(part)
            if !meshesSent.contains(key) {
                meshesSent.insert(key)
                out.append(Self.gpuMesh(key, MeshGenerator.mesh(for: part.shape, size: part.size, param: part.param, segments: 18)))
            }
            return key
        }

        static func columns(_ m: RigMatrix) -> [Float] {
            [m.c0.x, m.c0.y, m.c0.z, m.c0.w, m.c1.x, m.c1.y, m.c1.z, m.c1.w, m.c2.x, m.c2.y, m.c2.z, m.c2.w, m.c3.x, m.c3.y, m.c3.z, m.c3.w]
        }

        static func rgb(_ c: VColor) -> [Double] { [c.r.clamped(0, 1), c.g.clamped(0, 1), c.b.clamped(0, 1)] }

        /// Ink outlines suit solid parts big enough to see: tiny details and flat pieces (whose
        /// shells sit on one side only) are left without.
        static func wantsOutline(_ part: ModelSpec.Part, transform: RigMatrix) -> Bool {
            let flatShapes: Set<String> = ["plane", "disc", "disk", "ring", "prism", "wedge"]
            if flatShapes.contains(part.shape) { return false }
            let smallest: Float = Swift.min(part.size.x, Swift.min(part.size.y, part.size.z))
            let largest: Float = Swift.max(part.size.x, Swift.max(part.size.y, part.size.z))
            if smallest < largest * 0.12 { return false }
            let c0: SIMD4<Float> = transform.c0
            let scale: Float = (c0.x * c0.x + c0.y * c0.y + c0.z * c0.z).squareRoot()
            return largest * scale >= 0.3
        }

        static func outlineWidth(for size: SIMD3<Float>) -> Float {
            let extent: Float = Swift.max(size.x, Swift.max(size.y, size.z))
            return Swift.min(Swift.max(extent * 0.012, 0.004), 0.06)
        }

        // MARK: The set

        private func buildShot(_ index: Int, meshes: inout [GpuMeshDTO]) -> GpuShotDTO {
            shotIndex = index
            rigs.removeAll()
            rigsSent.removeAll()
            let s3d: Scene3D = VideoScene3D.build(plan, shot: index)
            set3D = s3d
            let l: Light3D = Light3D.from(s3d.look, night: s3d.night, linear: look.linear)
            light = l
            let environment: EnvironmentLook = s3d.look
            let meterTarget: Float
            if environment.space {
                meterTarget = 0.36
            } else if environment.interior {
                meterTarget = 0.24
            } else if s3d.night {
                meterTarget = 0.19
            } else if environment.underwater {
                meterTarget = 0.34
            } else {
                meterTarget = 0.44
            }
            var fogColor: [Double]? = nil
            var fogEnd: Float? = nil
            if l.fogDensity > 0.0001 {
                fogColor = Self.rgb(environment.fog)
                // Linear fog reaching full strength where the CPU renderer's exponential fog is
                // about 90%; the HD-2D diorama keeps its distance clearer still.
                let reach: Float = style == .hd2D ? 4 : 2.5
                fogEnd = Swift.min(reach / l.fogDensity, 3000)
            }
            var terrainKey: String? = nil
            var terrainColors: Blob? = nil
            if let terrain = s3d.terrain {
                let key: String = "terrain#\(index)"
                meshes.append(Self.gpuMesh(key, terrain.mesh()))
                var colors: [Float] = []
                colors.reserveCapacity(terrain.colors.count * 3)
                for c in terrain.colors {
                    colors.append(powf(c.x, 2.2))
                    colors.append(powf(c.y, 2.2))
                    colors.append(powf(c.z, 2.2))
                }
                terrainKey = key
                terrainColors = Blob(floats: colors)
            }
            var water: GpuWaterDTO? = nil
            if let level = s3d.waterLevel {
                water = GpuWaterDTO(level: level, color: Self.rgb(environment.water), reflectivity: style == .realistic ? 0.3 : 0.18)
            }
            // Scenery: every part with its whole world transform (prop × part).
            var props: [GpuPropDTO] = []
            for placed in s3d.props {
                for part in placed.parts {
                    let local: RigMatrix = RigMatrix.translation(part.position).times(RigMatrix.euler(degrees: part.rotation))
                    let world: RigMatrix = placed.transform.times(local)
                    let key: String = need(part, &meshes)
                    let finish: Finish3D = Finish3D.from(material: part.material)
                    var outline: Float = 0
                    if placed.outline && style == .toon3D && finish != .emissive && Self.wantsOutline(part, transform: placed.transform) {
                        outline = Self.outlineWidth(for: part.size)
                    }
                    props.append(GpuPropDTO(mesh: key, matrix: Self.columns(world), color: part.color, finish: finish.rawValue, outline: outline))
                }
            }
            let sunK: Float = Float(environment.sunIntensity) * (environment.interior ? 3.4 : 1)
            let ambK: Float = Float(environment.ambientIntensity) * (environment.interior ? 1.5 : 1)
            return GpuShotDTO(index: index, meterTarget: meterTarget, lightExposure: l.exposure, linear: look.linear, toon: style == .toon3D,
                              fogColor: fogColor, fogEnd: fogEnd, sunColor: Self.rgb(environment.sunColor), toSun: [l.toSun.x, l.toSun.y, l.toSun.z],
                              shadowAlpha: environment.interior ? 0.35 : 0.5, ambientColor: Self.rgb(environment.ambient),
                              fillColor: Self.rgb(environment.ground.mixed(environment.ambient, 0.5)), sunK: sunK, ambK: ambK,
                              terrain: terrainKey, terrainColors: terrainColors, water: water, props: props)
        }

        // MARK: A frame

        func frame(_ frame: VideoFrame, width: Int, height: Int) -> GpuFrameDTO {
            var meshes: [GpuMeshDTO] = []
            var shot: GpuShotDTO? = nil
            if frame.shotIndex != shotIndex { shot = buildShot(frame.shotIndex, meshes: &meshes) }
            let s3d: Scene3D = set3D!
            let l: Light3D = light!
            let cam: Camera3D = VideoCamera3D.camera(frame, terrain: s3d.terrain, style: style)
            var rigsOut: [GpuRigDTO] = []
            var spritesOut: [GpuSpriteDTO] = []
            let sprites: Bool = style == .hd2D
            for actor in frame.actors {
                let id: Int = actor.track.id
                if sprites && SpriteBoard.usesSprite(actor.track.kind) {
                    guard let sprite = spriteBoard.sprite(actor, local: frame.local, right: cam.basis.right, foliage: s3d.look.foliage, night: s3d.night) else { continue }
                    var image: Blob? = nil
                    if !spritesSent.contains(sprite.key) {
                        spritesSent.insert(sprite.key)
                        image = Blob(sprite.image.rgba)
                    }
                    let pose: ActorPose = actor.pose
                    spritesOut.append(GpuSpriteDTO(id: id, key: sprite.key, image: image, width: sprite.image.width, height: sprite.image.height, rows: sprite.rows,
                                                   position: [Float(pose.position.x), Float(pose.position.y + pose.bob), Float(pose.position.z)],
                                                   heightM: Float(VideoKinds.height(actor.track) * pose.growth)))
                    continue
                }
                let rig: VideoRig
                if let r = rigs[id] { rig = r } else { rig = VideoRigs.rig(for: actor.track); rigs[id] = rig }
                var parts: [GpuPartDTO]? = nil
                var outline: Float = 0
                if style == .toon3D && !rig.parts.contains(where: { Finish3D.from(material: $0.material) == .emissive }) {
                    // Without a hull for every part the lists would not line up: none at all then.
                    outline = Float(Swift.max(rig.height, 0.2)) * 0.012
                }
                if !rigsSent.contains(id) {
                    rigsSent.insert(id)
                    parts = rig.parts.map { GpuPartDTO(mesh: need($0, &meshes), color: $0.color, finish: Finish3D.from(material: $0.material).rawValue) }
                }
                let transforms: [RigMatrix] = VideoRigs.partTransforms(rig, track: actor.track, pose: actor.pose, time: frame.local)
                var flat: [Float] = []
                flat.reserveCapacity(transforms.count * 16)
                for m in transforms { flat.append(contentsOf: Self.columns(m)) }
                rigsOut.append(GpuRigDTO(id: id, parts: parts, outline: outline, transforms: Blob(floats: flat)))
            }
            let tint: SIMD3<Float> = SpriteBoard.tint(l)
            return GpuFrameDTO(shot: shot, meshes: meshes,
                               camera: [cam.eye.x, cam.eye.y, cam.eye.z, cam.target.x, cam.target.y, cam.target.z, cam.fovY, Swift.max(cam.near, 0.03)],
                               rigs: rigsOut, sprites: spritesOut, tint: [tint.x, tint.y, tint.z],
                               sky: sky(cam, l, frame: frame, width: width, height: height),
                               particles: particles(frame, cam, width: width, height: height),
                               focusY: Self.leadScreenY(frame, camera: cam, height: height),
                               look: [look.saturation, look.contrast, look.bloom, look.vignette, look.tiltShift])
        }

        // MARK: The sky (VideoCompositor.drawSky)

        private func sky(_ camera: Camera3D, _ light: Light3D, frame: VideoFrame, width: Int, height: Int) -> GpuSkyDTO {
            let seed: UInt64 = plan.seed &+ UInt64(frame.shotIndex)
            let lw: Int = 128
            let lh: Int = Swift.max(8, Int((Double(lw) * Double(height) / Double(width)).rounded()))
            var soft: Light3D = light
            soft.stars = 0
            let raster = SoftRaster3D(width: lw, height: lh, camera: camera, light: soft, look: look)
            raster.clearSky(seed: seed)
            let unit: Float = Float(height) / 720
            // Stars fixed in the sky, so they stay put while the camera moves.
            var stars: [Float] = []
            if light.stars > 0.01 {
                let count: Int = Int(420 * light.stars)
                for k in 0..<count {
                    let y: Double = VideoRandom.hash(k, 1, seed &+ 77) * 1.05 - 0.05
                    let a: Double = VideoRandom.hash(k, 2, seed &+ 77) * Double.pi * 2
                    let flat: Double = (1 - y * y).squareRoot()
                    let d = SIMD3<Float>(Float(cos(a) * flat), Float(y), Float(sin(a) * flat))
                    let far: SIMD3<Float> = camera.eye + d * 900
                    guard let p = camera.project(far, width: width, height: height) else { continue }
                    if p.x < 0 || p.y < 0 || p.x >= Float(width) || p.y >= Float(height) { continue }
                    let brightness: Float = Float((0.3 + 0.7 * VideoRandom.hash(k, 3, seed &+ 77)) * Double(light.stars))
                    let size: Float = (VideoRandom.hash(k, 4, seed &+ 77) > 0.85 ? 2.2 : 1.4) * unit
                    stars.append(contentsOf: [p.x, p.y, size, Swift.min(brightness, 1)])
                }
            }
            let focal: Float = camera.focal(height: height)
            var sun: [Float]? = nil
            if light.showSun, let p = camera.project(camera.eye + light.toSun * 900, width: width, height: height) {
                var c: SIMD3<Float> = light.sun * 1.6 + SIMD3<Float>(repeating: 0.4)
                let peak: Float = Swift.max(c.x, Swift.max(c.y, c.z))
                if peak > 1 { c = c / peak }
                sun = [p.x, p.y, focal * 0.034, c.x, c.y, c.z]
            }
            var moon: [Float]? = nil
            if light.showMoon && !light.showSun {
                let m = SIMD3<Float>(-0.45, 0.42, -0.79)
                let len: Float = (m.x * m.x + m.y * m.y + m.z * m.z).squareRoot()
                if let p = camera.project(camera.eye + m / len * 900, width: width, height: height) { moon = [p.x, p.y, focal * 0.04] }
            }
            return GpuSkyDTO(width: lw, height: lh, rgb: Blob(floats: raster.rgb), linear: light.linear, stars: Blob(floats: stars), sun: sun, moon: moon)
        }

        // MARK: Effects (VideoCompositor.drawParticles)

        private func particles(_ frame: VideoFrame, _ camera: Camera3D, width: Int, height: Int) -> [GpuParticleDTO] {
            let focal: Float = camera.focal(height: height)
            var out: [GpuParticleDTO] = []
            let additiveShapes: Set<VideoParticle.Shape> = [.spark, .star, .glow, .flame, .bolt, .streak, .note, .heart]
            for p in VideoParticles.particles(frame, seed: plan.seed) where p.alpha > 0.01 {
                let color: [Double] = [p.color.r.clamped(0, 1), p.color.g.clamped(0, 1), p.color.b.clamped(0, 1)]
                if p.screen {
                    let r: Float = Swift.max(Float(p.size) * Float(height) * 0.5, 0.8)
                    out.append(GpuParticleDTO(x: Float(p.position.x) * Float(width), y: Float(p.position.y) * Float(height), r: r,
                                              color: color, alpha: p.alpha.clamped(0, 1), solid: true, additive: false))
                    continue
                }
                let at = SIMD3<Float>(Float(p.position.x), Float(p.position.y), Float(p.position.z))
                guard let s = camera.project(at, width: width, height: height) else { continue }
                let r: Float = Swift.max(Float(p.size) * 0.6 * focal / s.depth, 0.8)
                if s.x + r < 0 || s.y + r < 0 || s.x - r > Float(width) || s.y - r > Float(height) { continue }
                out.append(GpuParticleDTO(x: s.x, y: s.y, r: r, color: color, alpha: p.alpha.clamped(0, 1), solid: false,
                                          additive: additiveShapes.contains(p.shape)))
            }
            return out
        }

        /// VideoProduction.leadScreenY: where the lead stands on screen (0 top … 1 bottom).
        static func leadScreenY(_ frame: VideoFrame, camera cam: Camera3D, height: Int) -> Double {
            guard let lead = frame.lead else { return 0.55 }
            let p = SIMD3<Float>(Float(lead.pose.position.x), Float(lead.pose.position.y + VideoKinds.height(lead.track) * 0.5), Float(lead.pose.position.z))
            guard let s = cam.project(p, width: height * 16 / 9, height: height) else { return 0.55 }
            return Double(s.y) / Double(height)
        }
    }
}
