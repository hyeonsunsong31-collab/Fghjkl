import Foundation

/// Where the 3D camera stands for a frame: the planned camera, pulled in until the lead
/// fills a fair share of the picture, and kept above the ground. Shared by every 3D
/// renderer so the GPU and CPU pictures match.
enum VideoCamera3D {
    static func camera(_ frame: VideoFrame, terrain: VideoTerrain?, style: VideoBrief.Style = .toon3D) -> Camera3D {
        var c: CameraState = frame.camera
        if style == .hd2D {
            // The diorama look: looking down on a miniature world.
            c.pitch = Swift.max(c.pitch, 0) + 10 * Double.pi / 180
        }
        var distance: Double = c.distance
        if let lead = frame.lead {
            let info: VideoKinds.Info = VideoKinds.info(lead.track.kind)
            let size: Double = Swift.max(info.height, info.length * 0.45) * lead.track.scale
            let half: Double = tan(c.fov * Double.pi / 360)
            // The lead at least 22% of the frame height (14% in the diorama look, which
            // shows more of the world around a crisp sprite).
            let share: Double = style == .hd2D ? 0.14 : 0.22
            let far: Double = size / (share * 2 * half)
            distance = Swift.min(distance, Swift.max(far, size * 1.4))
        }
        // The camera follows with a short delay; look a little ahead of a moving lead so it
        // stays in the picture with room in front.
        if let lead = frame.lead, frame.shot.camera.focus == lead.track.id {
            let v: P3 = lead.pose.velocity
            let speed: Double = v.horizontalLength
            if speed > 0.05 {
                let half: Double = tan(c.fov * Double.pi / 360) * distance
                let room: Double = Swift.min(speed * 0.3, half * 0.3)
                c.target = P3(lead.pose.position.x + v.x / speed * room, c.target.y, lead.pose.position.z + v.z / speed * room)
            }
        }
        let horizontal: Double = distance * cos(c.pitch)
        let offset = P3(sin(c.yaw) * horizontal, sin(c.pitch) * distance, cos(c.yaw) * horizontal)
        let eyeP: P3 = c.target.plus(offset).plus(c.offset)
        var eye = SIMD3<Float>(Float(eyeP.x), Float(eyeP.y), Float(eyeP.z))
        let target = SIMD3<Float>(Float(c.target.x + c.offset.x), Float(c.target.y + c.offset.y), Float(c.target.z + c.offset.z))
        if let t = terrain {
            let ground: Float = t.height(x: eye.x, z: eye.z)
            eye.y = Swift.max(eye.y, ground + 0.35)
        }
        return Camera3D(eye: eye, target: target, fovY: Float(c.fov), near: 0.08)
    }
}

/// Renders the 3D styles of a plan (3D animation, realistic, HD-2D) on the CPU.
final class SoftVideoRenderer {
    let plan: VideoPlan
    let width: Int
    let height: Int
    let style: VideoBrief.Style
    let look: Look3D
    let segments: Int

    private struct ShotSet {
        var scene: Scene3D
        var items: [Draw3D]
    }

    private struct RigMeshes {
        var rig: VideoRig
        var meshes: [MeshData]
        var colors: [SIMD3<Float>]
        var finishes: [Finish3D]
    }

    private var shots: [Int: ShotSet] = [:]
    private var rigs: [String: RigMeshes] = [:]
    private var meshes: [String: MeshData] = [:]
    private var sprites: [String: (PixelImage, Int)] = [:]

    init(plan: VideoPlan, width: Int, height: Int, style: VideoBrief.Style? = nil, segments: Int = 14) {
        self.plan = plan
        self.width = width
        self.height = height
        self.style = style ?? plan.style
        look = Look3D.forStyle(style ?? plan.style)
        self.segments = segments
    }

    func render(at t: Double) -> PixelImage { render(VideoFrame.make(plan, at: t)) }

    func render(_ frame: VideoFrame) -> PixelImage {
        let set: ShotSet = shotSet(frame.shotIndex)
        let camera: Camera3D = VideoCamera3D.camera(frame, terrain: set.scene.terrain, style: style)
        let light: Light3D = Light3D.from(frame.look, night: set.scene.night, linear: look.linear)
        let raster = SoftRaster3D(width: width, height: height, camera: camera, light: light, look: look)
        raster.time = Float(frame.time)
        raster.clearSky(seed: plan.seed &+ UInt64(frame.shotIndex))
        raster.blobs = blobs(frame, scene: set.scene)
        for item in set.items { raster.draw(item) }
        let spriteStyle: Bool = style == .hd2D
        for actor in frame.actors {
            if spriteStyle && !["castle", "house", "tree", "planet"].contains(actor.track.kind) {
                drawSprite(actor, frame: frame, raster: raster, light: light, scene: set.scene)
            } else {
                drawRig(actor, frame: frame, raster: raster)
            }
        }
        drawParticles(frame, raster: raster)
        var focus: Float = 6
        if let lead = frame.lead {
            let p = SIMD3<Float>(Float(lead.pose.position.x), Float(lead.pose.position.y), Float(lead.pose.position.z))
            let d: SIMD3<Float> = p - camera.eye
            focus = (d.x * d.x + d.y * d.y + d.z * d.z).squareRoot()
        }
        return raster.finish(focusDepth: focus, fade: Float(frame.fade), fadeWhite: frame.fadeWhite, seed: plan.seed &+ UInt64(frame.time * 30))
    }

    // MARK: Scene

    private func mesh(_ part: ModelSpec.Part) -> MeshData {
        let key: String = "\(part.shape)|\(part.size.x)|\(part.size.y)|\(part.size.z)|\(part.param)"
        if let m = meshes[key] { return m }
        let m: MeshData = MeshGenerator.mesh(for: part.shape, size: part.size, param: part.param, segments: segments)
        meshes[key] = m
        return m
    }

    private func colour(_ hex: String) -> SIMD3<Float> {
        Light3D.toLinear(VColor(hex: hex), look.linear)
    }

    private func shotSet(_ index: Int) -> ShotSet {
        if let s = shots[index] { return s }
        let scene: Scene3D = VideoScene3D.build(plan, shot: index)
        var items: [Draw3D] = []
        if let t = scene.terrain {
            var cols: [SIMD3<Float>] = t.colors
            if look.linear {
                cols = cols.map { SIMD3<Float>(powf($0.x, 2.2), powf($0.y, 2.2), powf($0.z, 2.2)) }
            }
            items.append(Draw3D(mesh: t.mesh(), transform: .identity, color: SIMD3(repeating: 0.5), vertexColors: cols, finish: .ground, group: 0))
        }
        if let level = scene.waterLevel {
            let sx: Float = scene.maxX - scene.minX
            let sz: Float = scene.maxZ - scene.minZ
            var water: MeshData = MeshGenerator.mesh(for: "plane", size: SIMD3(1, 0.004, 1), segments: 8)
            water = water.scaled(SIMD3(sx, 1, sz))
            let at = SIMD3<Float>((scene.minX + scene.maxX) / 2, level, (scene.minZ + scene.maxZ) / 2)
            items.append(Draw3D(mesh: water, transform: RigMatrix.translation(at), color: Light3D.toLinear(scene.look.water, look.linear), vertexColors: nil,
                                finish: .water, group: 0))
        }
        for (k, placed) in scene.props.enumerated() {
            let g: Int32 = placed.outline ? Int32(1000 + k) : 0
            for part in placed.parts {
                let m: RigMatrix = placed.transform.times(RigMatrix.translation(part.position)).times(RigMatrix.euler(degrees: part.rotation))
                items.append(Draw3D(mesh: mesh(part), transform: m, color: colour(part.color), vertexColors: nil,
                                    finish: Finish3D.from(material: part.material), group: g))
            }
        }
        let set = ShotSet(scene: scene, items: items)
        shots[index] = set
        return set
    }

    private func blobs(_ frame: VideoFrame, scene: Scene3D) -> [ShadowBlob] {
        guard !scene.look.space || scene.setting == "moon" || scene.setting == "mars" else { return [] }
        var out: [ShadowBlob] = []
        for actor in frame.actors {
            let info: VideoKinds.Info = VideoKinds.info(actor.track.kind)
            let h: Double = info.height * actor.track.scale * actor.pose.growth
            let ground: Float = scene.terrain?.height(x: Float(actor.pose.position.x), z: Float(actor.pose.position.z)) ?? 0
            let air: Double = actor.pose.position.y + actor.pose.bob - Double(ground)
            let k: Double = (1 - air / Swift.max(h * 3, 0.6)).clamped(0, 1)
            if k < 0.05 { continue }
            let r: Double = Swift.max(info.length, info.height * 0.6) * actor.track.scale * actor.pose.growth * 0.55
            out.append(ShadowBlob(x: Float(actor.pose.position.x), z: Float(actor.pose.position.z), radius: Float(Swift.max(r, 0.08)),
                                  strength: Float(0.55 * k)))
        }
        return out
    }

    // MARK: Actors

    private func rigMeshes(_ track: ActorTrack, shot: Int) -> RigMeshes {
        let key: String = "\(shot)|\(track.id)|\(track.kind)"
        if let r = rigs[key] { return r }
        let rig: VideoRig = VideoRigs.rig(for: track)
        var ms: [MeshData] = []
        var cs: [SIMD3<Float>] = []
        var fs: [Finish3D] = []
        for part in rig.parts {
            ms.append(mesh(part))
            cs.append(colour(part.color))
            fs.append(Finish3D.from(material: part.material))
        }
        let r = RigMeshes(rig: rig, meshes: ms, colors: cs, finishes: fs)
        rigs[key] = r
        return r
    }

    private func drawRig(_ actor: PosedActor, frame: VideoFrame, raster: SoftRaster3D) {
        let r: RigMeshes = rigMeshes(actor.track, shot: frame.shotIndex)
        let transforms: [RigMatrix] = VideoRigs.partTransforms(r.rig, track: actor.track, pose: actor.pose, time: frame.local)
        let g: Int32 = Int32(actor.track.id + 1)
        for i in 0..<r.meshes.count {
            raster.draw(Draw3D(mesh: r.meshes[i], transform: transforms[i], color: r.colors[i], vertexColors: nil, finish: r.finishes[i], group: g))
        }
    }

    private func drawSprite(_ actor: PosedActor, frame: VideoFrame, raster: SoftRaster3D, light: Light3D, scene: Scene3D) {
        let track: ActorTrack = actor.track
        let pose: ActorPose = actor.pose
        let name: String = PixelArt.spriteName(for: track.kind)
        guard let sprite = PixelArt.sprites[name] else { return }
        let moving: Bool = pose.speed > 0.08
        let frameIndex: Int = PixelArt.frame(sprite, action: track.action(at: frame.local), moving: moving, phase: pose.phase)
        // Facing on screen: compare the heading with the camera's right.
        let right: SIMD3<Float> = raster.basis.right
        let heading = SIMD3<Float>(Float(sin(pose.heading)), 0, Float(cos(pose.heading)))
        var facingRight: Bool = heading.x * right.x + heading.z * right.z >= 0
        if pose.spin != 0 && cos(pose.spin) < 0 { facingRight = !facingRight }
        let key: String = "\(name)|\(track.color)|\(track.accent)|\(frameIndex)|\(facingRight)|\(track.id % 5)"
        var image: PixelImage
        var rows: Int
        if let hit = sprites[key] {
            image = hit.0
            rows = hit.1
        } else {
            image = PixelArt.image(kind: track.kind, color: track.color, accent: track.accent, frame: frameIndex, flip: !facingRight,
                                   seed: UInt64(track.id), foliage: scene.look.foliage, night: scene.night)
            // Trim empty rows below the feet so the sprite stands on the ground.
            var bottom: Int = 0
            var top: Int = image.height
            for y in 0..<image.height {
                for x in 0..<image.width where image.rgba[(y * image.width + x) * 4 + 3] > 127 {
                    bottom = Swift.max(bottom, y)
                    top = Swift.min(top, y)
                }
            }
            if bottom + 1 < image.height {
                var cropped = PixelImage(width: image.width, height: bottom + 1)
                for y in 0...bottom {
                    for x in 0..<image.width {
                        let s: Int = (y * image.width + x) * 4
                        for c in 0..<4 { cropped.rgba[s + c] = image.rgba[s + c] }
                    }
                }
                image = cropped
            }
            rows = Swift.max(bottom - top + 1, 1)
            sprites[key] = (image, rows)
        }
        let heightM: Float = Float(VideoKinds.height(track) * pose.growth)
        let feet = SIMD3<Float>(Float(pose.position.x), Float(pose.position.y + pose.bob), Float(pose.position.z))
        // Sprites take the scene's light: ambient plus some sun.
        var tint: SIMD3<Float> = light.skyAmbient * 0.75 + light.sun * 0.45
        let peak: Float = Swift.max(tint.x, Swift.max(tint.y, tint.z))
        if peak > 1.25 { tint = tint * (1.25 / peak) }
        tint = SIMD3<Float>(Swift.max(tint.x, 0.25), Swift.max(tint.y, 0.25), Swift.max(tint.z, 0.25))
        raster.drawSprite(image, feet: feet, heightMetres: heightM, contentRows: rows, tint: tint, group: Int32(track.id + 1))
    }

    // MARK: Effects

    private func drawParticles(_ frame: VideoFrame, raster: SoftRaster3D) {
        let particles: [VideoParticle] = VideoParticles.particles(frame, seed: plan.seed)
        for p in particles where p.alpha > 0.01 {
            let c: SIMD3<Float> = Light3D.toLinear(p.color, look.linear)
            if p.screen {
                // Weather drawn over the picture: rain streaks, snowflakes.
                let x: Float = Float(p.position.x) * Float(width)
                let y: Float = Float(p.position.y) * Float(height)
                let r: Float = Swift.max(Float(p.size) * Float(height) * 0.5, 0.6)
                screenDot(raster, x: x, y: y, r: r, color: c, alpha: Float(p.alpha))
                continue
            }
            let at = SIMD3<Float>(Float(p.position.x), Float(p.position.y), Float(p.position.z))
            let additive: Bool = [.spark, .star, .glow, .flame, .bolt, .streak, .note, .heart].contains(p.shape)
            raster.drawGlow(at: at, radiusMetres: Float(p.size) * 0.6, color: c * (additive ? 1.4 : 1), alpha: Float(p.alpha), additive: additive)
        }
    }

    private func screenDot(_ raster: SoftRaster3D, x: Float, y: Float, r: Float, color: SIMD3<Float>, alpha: Float) {
        let x0: Int = Swift.max(Int((x - r).rounded(.down)), 0)
        let x1: Int = Swift.min(Int((x + r).rounded(.up)), raster.width - 1)
        let y0: Int = Swift.max(Int((y - r).rounded(.down)), 0)
        let y1: Int = Swift.min(Int((y + r).rounded(.up)), raster.height - 1)
        if x0 > x1 || y0 > y1 { return }
        for yy in y0...y1 {
            for xx in x0...x1 {
                let dx: Float = (Float(xx) + 0.5 - x) / r
                let dy: Float = (Float(yy) + 0.5 - y) / r
                let d2: Float = dx * dx + dy * dy
                if d2 >= 1 { continue }
                let k: Float = alpha * (1 - d2)
                let i: Int = (yy * raster.width + xx) * 3
                raster.rgb[i] += (color.x - raster.rgb[i]) * k
                raster.rgb[i + 1] += (color.y - raster.rgb[i + 1]) * k
                raster.rgb[i + 2] += (color.z - raster.rgb[i + 2]) * k
            }
        }
    }
}
