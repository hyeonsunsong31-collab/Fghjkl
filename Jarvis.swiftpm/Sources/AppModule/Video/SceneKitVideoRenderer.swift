import KyoraCore
import Foundation
import UIKit
import SceneKit
import Metal
import simd
import os

/// The 3D styles drawn on the GPU with SceneKit: the same sets, jointed characters, pixel
/// sprites and camera as the CPU renderer, many times faster on an iPad. The sky is left
/// transparent; the compositor paints the CPU renderer's sky behind it.
final class SceneKitVideoRenderer {
    let plan: VideoPlan
    let style: VideoBrief.Style
    let width: Int
    let height: Int
    let look: Look3D
    private let renderer: SCNRenderer
    private var scene = SCNScene()
    private let cameraNode = SCNNode()
    private let sunNode = SCNNode()
    private let ambientNode = SCNNode()
    private let fillNode = SCNNode()
    private var shotIndex: Int = -1
    private(set) var set3D: Scene3D?
    private(set) var light: Light3D?
    private(set) var camera3D: Camera3D?
    private var rigs: [Int: ActorRig] = [:]
    private var spriteNodes: [Int: SCNNode] = [:]
    private var geometries: [String: SCNGeometry] = [:]
    private var materials: [String: SCNMaterial] = [:]
    private var outlineMaterials: [Int: SCNMaterial] = [:]
    private var spriteMaterials: [String: SCNMaterial] = [:]
    private let spriteBoard = SpriteBoard()
    /// Exposure in the light's own units, metered from frame to frame like a camera.
    private(set) var exposure: Float = 1
    /// A correction asked for by the quality check (1 = none).
    var exposureBias: Float = 1
    private var meterTarget: Float = 0.42

    private struct ActorRig {
        var rig: VideoRig
        var parts: [SCNNode]
        var outlines: [SCNNode]
    }

    init?(plan: VideoPlan, style: VideoBrief.Style, width: Int, height: Int) {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        self.plan = plan
        self.style = style
        self.width = width
        self.height = height
        look = Look3D.forStyle(style)
        renderer = SCNRenderer(device: device, options: nil)
        renderer.autoenablesDefaultLighting = false
        let camera = SCNCamera()
        camera.zNear = 0.05
        camera.zFar = 3000
        camera.wantsHDR = false
        cameraNode.camera = camera
    }

    // MARK: Frames

    /// The frame without its sky (transparent there), or nil when the GPU gave nothing.
    func render(_ frame: VideoFrame) -> CGImage? {
        if frame.shotIndex != shotIndex {
            buildShot(frame.shotIndex)
        }
        guard let s3d = set3D else { return nil }
        let cam: Camera3D = VideoCamera3D.camera(frame, terrain: s3d.terrain, style: style)
        camera3D = cam
        place(camera: cam)
        updateActors(frame, camera: cam)
        if frame.shotIndex == shotIndex && probeNeeded {
            // A small first look at a new shot sets the exposure before the real frame.
            probeNeeded = false
            for _ in 0..<2 {
                applyLights()
                let probe: UIImage = renderer.snapshot(atTime: frame.time, with: CGSize(width: 96, height: 54), antialiasingMode: .none)
                if let cg = probe.cgImage { meter(cg, damping: 1) }
            }
        }
        applyLights()
        let started = Date()
        let size = CGSize(width: Swift.max(16, Int(Double(width) * scale)), height: Swift.max(16, Int(Double(height) * scale)))
        let image: UIImage = renderer.snapshot(atTime: frame.time, with: size, antialiasingMode: .multisampling2X)
        let seconds: Double = Date().timeIntervalSince(started)
        adapt(seconds)
        guard let cg = image.cgImage else { return nil }
        meter(cg, damping: 0.5)
        return cg
    }

    /// Part of the video size the GPU draws at (the compositor enlarges it smoothly).
    private(set) var scale: Double = 1
    private var recent: [Double] = []
    /// Seconds per GPU frame, averaged over the frames drawn so far.
    private(set) var averageSeconds: Double = 0
    private var frames: Int = 0

    /// A slow GPU (an old iPad, a virtual machine) draws smaller pictures rather than taking
    /// minutes per video: half size above 0.6 s a frame, a third above 1.5 s.
    private func adapt(_ seconds: Double) {
        frames += 1
        averageSeconds += (seconds - averageSeconds) / Double(frames)
        recent.append(seconds)
        if recent.count > 3 { recent.removeFirst() }
        guard recent.count == 3 else { return }
        let mean: Double = recent.reduce(0, +) / 3
        var next: Double = scale
        if mean > 1.5 && scale > 0.34 {
            next = Swift.max(scale * 0.5, 0.34)
        } else if mean > 0.6 && scale > 0.5 {
            next = 0.5
        }
        if next != scale {
            let before: String = String(format: "%.2f", mean)
            Log.tools.info("Video: the GPU takes \(before, privacy: .public) s a frame; drawing at \(Int(next * 100), privacy: .public)% size")
            scale = next
            recent.removeAll()
        }
    }

    /// The exposure the compositor should give the sky, in the light's units.
    var skyExposure: Float {
        let base: Float = light?.exposure ?? 1
        return exposure * exposureBias * base
    }

    private var probeNeeded: Bool = true

    // MARK: Exposure

    /// Measures the drawn (opaque) part of a frame and moves the exposure towards the
    /// place's target brightness.
    private func meter(_ image: CGImage, damping: Float) {
        let w: Int = 32
        let h: Int = 18
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let drawn: Bool = bytes.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) -> Bool in
            let info: UInt32 = CGImageAlphaInfo.premultipliedLast.rawValue
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info) else { return false }
            ctx.interpolationQuality = .low
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return }
        var logSum: Float = 0
        var count: Int = 0
        var i: Int = 0
        while i < w * h {
            let a: Float = Float(bytes[i * 4 + 3]) / 255
            if a > 0.5 {
                let r: Float = Float(bytes[i * 4]) / 255 / a
                let g: Float = Float(bytes[i * 4 + 1]) / 255 / a
                let b: Float = Float(bytes[i * 4 + 2]) / 255 / a
                let l: Float = 0.2126 * r + 0.7152 * g + 0.0722 * b
                logSum += logf(Swift.max(l, 0.004))
                count += 1
            }
            i += 1
        }
        guard count >= w * h / 20 else { return }
        let average: Float = expf(logSum / Float(count))
        // Display brightness goes as light^(1/2.2): scale the light by the ratio to the 2.2.
        let ratio: Float = meterTarget / Swift.max(average, 0.004)
        var step: Float = powf(ratio, 2.2)
        step = Swift.min(Swift.max(step, 0.5), 2)
        step = powf(step, damping)
        let maximum: Float = look.linear ? 5 : 4
        exposure = Swift.min(Swift.max(exposure * step, 0.35), maximum)
    }

    // MARK: The set

    private func buildShot(_ index: Int) {
        shotIndex = index
        probeNeeded = true
        rigs.removeAll()
        spriteNodes.removeAll()
        let s3d: Scene3D = VideoScene3D.build(plan, shot: index)
        set3D = s3d
        let l: Light3D = Light3D.from(s3d.look, night: s3d.night, linear: look.linear)
        light = l
        let environment: EnvironmentLook = s3d.look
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
        let next = SCNScene()
        next.background.contents = UIColor.clear
        if l.fogDensity > 0.0001 {
            next.fogColor = Self.uiColor(environment.fog)
            next.fogStartDistance = 0
            // Linear fog reaching full strength where the CPU renderer's exponential fog is
            // about 90%; the HD-2D diorama keeps its distance clearer still.
            let reach: Float = style == .hd2D ? 4 : 2.5
            next.fogEndDistance = CGFloat(Swift.min(reach / l.fogDensity, 3000))
            next.fogDensityExponent = 1
        }
        // Lights.
        let sun = SCNLight()
        sun.type = .directional
        sun.color = Self.uiColor(environment.sunColor)
        sun.castsShadow = true
        sun.shadowMode = .forward
        sun.shadowRadius = 2
        sun.shadowSampleCount = 4
        sun.shadowMapSize = CGSize(width: 1024, height: 1024)
        sun.shadowColor = UIColor(white: 0, alpha: environment.interior ? 0.35 : 0.5)
        sun.automaticallyAdjustsShadowProjection = true
        sun.maximumShadowDistance = 80
        sunNode.light = sun
        sunNode.simdOrientation = simd_quatf(from: SIMD3<Float>(0, 0, -1), to: Self.normalize(-l.toSun))
        let ambient = SCNLight()
        ambient.type = .ambient
        ambient.color = Self.uiColor(environment.ambient)
        ambientNode.light = ambient
        let fill = SCNLight()
        fill.type = .directional
        fill.color = Self.uiColor(environment.ground.mixed(environment.ambient, 0.5))
        fill.castsShadow = false
        fillNode.light = fill
        fillNode.simdOrientation = simd_quatf(from: SIMD3<Float>(0, 0, -1), to: SIMD3<Float>(0, 1, 0))
        next.rootNode.addChildNode(sunNode)
        next.rootNode.addChildNode(ambientNode)
        next.rootNode.addChildNode(fillNode)
        next.rootNode.addChildNode(cameraNode)
        // Ground and water.
        if let terrain = s3d.terrain {
            let mesh: MeshData = terrain.mesh()
            let colors: [SIMD3<Float>] = terrain.colors.map { c in SIMD3<Float>(powf(c.x, 2.2), powf(c.y, 2.2), powf(c.z, 2.2)) }
            let geometry: SCNGeometry = Self.geometry(mesh, colors: colors)
            geometry.materials = [material(white: true, finish: .ground)]
            let node = SCNNode(geometry: geometry)
            node.castsShadow = false
            next.rootNode.addChildNode(node)
        }
        if let level = s3d.waterLevel {
            let floor = SCNFloor()
            floor.reflectivity = style == .realistic ? 0.3 : 0.18
            floor.reflectionResolutionScaleFactor = 0.5
            floor.reflectionFalloffEnd = 40
            let m = SCNMaterial()
            m.diffuse.contents = Self.uiColor(environment.water)
            if style == .toon3D {
                m.lightingModel = .lambert
            } else {
                m.lightingModel = .physicallyBased
                m.roughness.contents = NSNumber(value: 0.12)
                m.metalness.contents = NSNumber(value: 0.0)
            }
            floor.materials = [m]
            let node = SCNNode(geometry: floor)
            node.simdPosition = SIMD3<Float>(0, level, 0)
            node.castsShadow = false
            next.rootNode.addChildNode(node)
        }
        // Scenery, merged into a few draw calls. Every part gets its whole world transform
        // (prop × part) on a node of its own: flattening a nested hierarchy lost the props'
        // own placement and piled them all up at the origin.
        let props = SCNNode()
        let hulls = SCNNode()
        for placed in s3d.props {
            for part in placed.parts {
                let local: RigMatrix = RigMatrix.translation(part.position).times(RigMatrix.euler(degrees: part.rotation))
                let world: simd_float4x4 = Self.matrix(placed.transform.times(local))
                let geometry: SCNGeometry = cachedGeometry(part)
                let finish: Finish3D = Finish3D.from(material: part.material)
                // Copies share the vertex data but each has its own materials.
                let node = SCNNode(geometry: geometry.copy() as? SCNGeometry)
                node.geometry?.materials = [material(hex: part.color, finish: finish)]
                node.simdTransform = world
                props.addChildNode(node)
                if placed.outline && style == .toon3D && finish != .emissive && Self.wantsOutline(part, transform: placed.transform) {
                    let hull = SCNNode(geometry: geometry.copy() as? SCNGeometry)
                    hull.geometry?.materials = [outlineMaterial(width: Self.outlineWidth(for: part.size))]
                    hull.simdTransform = world
                    hull.castsShadow = false
                    hulls.addChildNode(hull)
                }
            }
        }
        next.rootNode.addChildNode(props.flattenedClone())
        if !hulls.childNodes.isEmpty { next.rootNode.addChildNode(hulls.flattenedClone()) }
        scene = next
        renderer.scene = next
        renderer.pointOfView = cameraNode
        exposure = 1
    }

    private func applyLights() {
        guard let s3d = set3D else { return }
        let e: Float = exposure * exposureBias * (light?.exposure ?? 1)
        let environment: EnvironmentLook = s3d.look
        let sunK: Float = Float(environment.sunIntensity) * (environment.interior ? 3.4 : 1)
        let ambK: Float = Float(environment.ambientIntensity) * (environment.interior ? 1.5 : 1)
        if look.linear {
            sunNode.light?.intensity = CGFloat(1000 * 1.3 * sunK * e)
            ambientNode.light?.intensity = CGFloat(1000 * 0.62 * ambK * e)
            fillNode.light?.intensity = CGFloat(1000 * 0.22 * ambK * e)
        } else {
            sunNode.light?.intensity = CGFloat(1000 * 0.95 * sunK * e)
            ambientNode.light?.intensity = CGFloat(1000 * 0.8 * ambK * e)
            fillNode.light?.intensity = CGFloat(1000 * 0.3 * ambK * e)
        }
        // Sprites are not lit by SceneKit: they take the scene's light here.
        if let l = light {
            let t: SIMD3<Float> = SpriteBoard.tint(l) * e
            let value = NSValue(scnVector3: SCNVector3(t.x, t.y, t.z))
            for (_, m) in spriteMaterials { m.setValue(value, forKey: "tintColor") }
        }
    }

    private func place(camera cam: Camera3D) {
        cameraNode.camera?.fieldOfView = CGFloat(cam.fovY)
        cameraNode.camera?.zNear = Double(Swift.max(cam.near, 0.03))
        cameraNode.simdPosition = cam.eye
        cameraNode.simdLook(at: cam.target, up: SIMD3<Float>(0, 1, 0), localFront: SIMD3<Float>(0, 0, -1))
    }

    // MARK: Characters

    private func updateActors(_ frame: VideoFrame, camera cam: Camera3D) {
        var seen: Set<Int> = []
        let sprites: Bool = style == .hd2D
        for actor in frame.actors {
            let id: Int = actor.track.id
            seen.insert(id)
            if sprites && SpriteBoard.usesSprite(actor.track.kind) {
                updateSprite(actor, frame: frame, camera: cam)
                continue
            }
            let r: ActorRig = rig(for: actor.track)
            let transforms: [RigMatrix] = VideoRigs.partTransforms(r.rig, track: actor.track, pose: actor.pose, time: frame.local)
            var i: Int = 0
            while i < r.parts.count && i < transforms.count {
                let m: simd_float4x4 = Self.matrix(transforms[i])
                r.parts[i].simdTransform = m
                r.parts[i].isHidden = false
                if i < r.outlines.count {
                    r.outlines[i].simdTransform = m
                    r.outlines[i].isHidden = false
                }
                i += 1
            }
        }
        // Characters off stage in this frame.
        for (id, r) in rigs where !seen.contains(id) {
            for n in r.parts { n.isHidden = true }
            for n in r.outlines { n.isHidden = true }
        }
        for (id, n) in spriteNodes where !seen.contains(id) { n.isHidden = true }
    }

    private func rig(for track: ActorTrack) -> ActorRig {
        if let r = rigs[track.id] { return r }
        let rig: VideoRig = VideoRigs.rig(for: track)
        var parts: [SCNNode] = []
        var outlines: [SCNNode] = []
        let width: Float = Float(Swift.max(rig.height, 0.2)) * 0.012
        for part in rig.parts {
            let geometry: SCNGeometry = cachedGeometry(part)
            let finish: Finish3D = Finish3D.from(material: part.material)
            let node = SCNNode(geometry: geometry.copy() as? SCNGeometry)
            node.geometry?.materials = [material(hex: part.color, finish: finish)]
            scene.rootNode.addChildNode(node)
            parts.append(node)
            if style == .toon3D && finish != .emissive {
                let hull = SCNNode(geometry: geometry.copy() as? SCNGeometry)
                hull.geometry?.materials = [outlineMaterial(width: width)]
                hull.castsShadow = false
                scene.rootNode.addChildNode(hull)
                outlines.append(hull)
            }
        }
        // Without a hull for every part, the lists would not line up: keep them parallel.
        if outlines.count != parts.count { outlines = [] }
        let r = ActorRig(rig: rig, parts: parts, outlines: outlines)
        rigs[track.id] = r
        return r
    }

    private func updateSprite(_ actor: PosedActor, frame: VideoFrame, camera cam: Camera3D) {
        guard let s3d = set3D else { return }
        guard let sprite = spriteBoard.sprite(actor, local: frame.local, right: cam.basis.right, foliage: s3d.look.foliage, night: s3d.night) else { return }
        let node: SCNNode
        if let n = spriteNodes[actor.track.id] {
            node = n
        } else {
            node = SCNNode()
            let constraint = SCNBillboardConstraint()
            constraint.freeAxes = .Y
            node.constraints = [constraint]
            scene.rootNode.addChildNode(node)
            spriteNodes[actor.track.id] = node
        }
        let heightM: Float = Float(VideoKinds.height(actor.track) * actor.pose.growth)
        let perPixel: Float = heightM / Float(Swift.max(sprite.rows, 1))
        let w: CGFloat = CGFloat(Float(sprite.image.width) * perPixel)
        let h: CGFloat = CGFloat(Float(sprite.image.height) * perPixel)
        let plane: SCNPlane
        if let p = node.geometry as? SCNPlane {
            plane = p
        } else {
            plane = SCNPlane(width: w, height: h)
            node.geometry = plane
        }
        plane.width = w
        plane.height = h
        plane.materials = [spriteMaterial(sprite)]
        // The plane's bottom edge at the feet.
        node.pivot = SCNMatrix4MakeTranslation(0, -Float(h) / 2, 0)
        node.simdPosition = SIMD3<Float>(Float(actor.pose.position.x), Float(actor.pose.position.y + actor.pose.bob), Float(actor.pose.position.z))
        node.isHidden = false
    }

    private func spriteMaterial(_ sprite: SpriteBoard.Sprite) -> SCNMaterial {
        if let m = spriteMaterials[sprite.key] { return m }
        let m = SCNMaterial()
        m.lightingModel = .constant
        if let cg = VideoCompositor.cgImage(sprite.image, opaque: false) { m.diffuse.contents = UIImage(cgImage: cg) }
        m.diffuse.magnificationFilter = .nearest
        m.diffuse.minificationFilter = .nearest
        m.diffuse.mipFilter = .none
        m.isDoubleSided = true
        m.shaderModifiers = [.fragment: Self.spriteShader]
        let t: SIMD3<Float> = light.map { SpriteBoard.tint($0) } ?? SIMD3<Float>(1, 1, 1)
        m.setValue(NSValue(scnVector3: SCNVector3(t.x, t.y, t.z)), forKey: "tintColor")
        spriteMaterials[sprite.key] = m
        return m
    }

    // MARK: Materials

    static let celShader: String = """
    #pragma body
    float ndl = max(dot(_surface.normal, _light.direction), 0.0);
    float lit = smoothstep(0.08, 0.16, ndl);
    float full = smoothstep(0.5, 0.58, ndl);
    _lightingContribution.diffuse += _light.intensity.rgb * (0.45 * lit + 0.55 * full);
    """

    static let outlineShader: String = """
    #pragma arguments
    float outlineWidth;
    #pragma body
    _geometry.position.xyz += _geometry.normal * outlineWidth;
    """

    static let spriteShader: String = """
    #pragma arguments
    float3 tintColor;
    #pragma body
    if (_output.color.a < 0.5) {
        discard_fragment();
    }
    _output.color.rgb = _output.color.rgb * tintColor;
    """

    private func material(hex: String, finish: Finish3D) -> SCNMaterial {
        let key: String = hex + "|\(finish.rawValue)"
        if let m = materials[key] { return m }
        let m: SCNMaterial = baseMaterial(Self.uiColor(VColor(hex: hex)), finish: finish)
        materials[key] = m
        return m
    }

    private func material(white: Bool, finish: Finish3D) -> SCNMaterial {
        let key: String = "white|\(finish.rawValue)"
        if let m = materials[key] { return m }
        let m: SCNMaterial = baseMaterial(UIColor.white, finish: finish)
        materials[key] = m
        return m
    }

    private func baseMaterial(_ color: UIColor, finish: Finish3D) -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = color
        m.isDoubleSided = true
        if finish == .emissive {
            m.lightingModel = .constant
            m.emission.contents = color
            return m
        }
        if style == .toon3D {
            m.lightingModel = .lambert
            m.shaderModifiers = [.lightingModel: Self.celShader]
            return m
        }
        m.lightingModel = .physicallyBased
        var roughness: Double = 0.7
        var metalness: Double = 0
        switch finish {
        case .metal:
            roughness = 0.32
            metalness = 0.85
        case .plastic:
            roughness = 0.42
        case .glass:
            roughness = 0.06
            m.transparency = 0.55
            m.transparencyMode = .dualLayer
        case .water:
            roughness = 0.1
        case .stone:
            roughness = 0.9
        case .wood:
            roughness = 0.75
        case .ground:
            roughness = 0.95
        default:
            roughness = 0.8
        }
        m.roughness.contents = NSNumber(value: roughness)
        m.metalness.contents = NSNumber(value: metalness)
        return m
    }

    private func outlineMaterial(width: Float) -> SCNMaterial {
        // Widths in steps of 2 mm share a material.
        let bucket: Int = Swift.max(1, Int((width * 500).rounded()))
        if let m = outlineMaterials[bucket] { return m }
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor(red: 0.07, green: 0.06, blue: 0.09, alpha: 1)
        m.cullMode = .front
        m.isDoubleSided = false
        m.shaderModifiers = [.geometry: Self.outlineShader]
        m.setValue(NSNumber(value: Float(bucket) / 500), forKey: "outlineWidth")
        outlineMaterials[bucket] = m
        return m
    }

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

    // MARK: Geometry

    private func cachedGeometry(_ part: ModelSpec.Part) -> SCNGeometry {
        let key: String = "\(part.shape)|\(part.size.x)|\(part.size.y)|\(part.size.z)|\(part.param)"
        if let g = geometries[key] { return g }
        let mesh: MeshData = MeshGenerator.mesh(for: part.shape, size: part.size, param: part.param, segments: 18)
        let g: SCNGeometry = Self.geometry(mesh, colors: nil)
        geometries[key] = g
        return g
    }

    /// A SceneKit geometry from a core mesh, its triangles wound counter-clockwise around
    /// their normals as SceneKit expects (so back faces and outline hulls cull correctly).
    static func geometry(_ m: MeshData, colors: [SIMD3<Float>]?) -> SCNGeometry {
        let positions: [SCNVector3] = m.positions.map { SCNVector3($0.x, $0.y, $0.z) }
        var normalsIn: [SIMD3<Float>] = m.normals
        if normalsIn.count != m.positions.count { normalsIn = [SIMD3<Float>](repeating: SIMD3<Float>(0, 1, 0), count: m.positions.count) }
        let normals: [SCNVector3] = normalsIn.map { SCNVector3($0.x, $0.y, $0.z) }
        var indices: [UInt32] = m.indices
        // Agreement of the winding with the normals, summed over the triangles.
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
                let face: SIMD3<Float> = simd_cross(b - a, c - a)
                let n: SIMD3<Float> = normalsIn[ia] + normalsIn[ib] + normalsIn[ic]
                agreement += simd_dot(face, n)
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
        var sources: [SCNGeometrySource] = [SCNGeometrySource(vertices: positions), SCNGeometrySource(normals: normals)]
        if let colors, colors.count == m.positions.count {
            var flat: [Float] = []
            flat.reserveCapacity(colors.count * 3)
            for c in colors {
                flat.append(c.x)
                flat.append(c.y)
                flat.append(c.z)
            }
            let data: Data = flat.withUnsafeBufferPointer { (buffer: UnsafeBufferPointer<Float>) -> Data in Data(buffer: buffer) }
            sources.append(SCNGeometrySource(data: data, semantic: .color, vectorCount: colors.count, usesFloatComponents: true,
                                             componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 12))
        }
        let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
        return SCNGeometry(sources: sources, elements: [element])
    }

    static func matrix(_ m: RigMatrix) -> simd_float4x4 {
        simd_float4x4(columns: (m.c0, m.c1, m.c2, m.c3))
    }

    static func normalize(_ v: SIMD3<Float>) -> SIMD3<Float> {
        let l: Float = simd_length(v)
        return l > 1e-6 ? v / l : SIMD3<Float>(0, -1, 0)
    }

    static func uiColor(_ c: VColor) -> UIColor {
        UIColor(red: CGFloat(c.r.clamped(0, 1)), green: CGFloat(c.g.clamped(0, 1)), blue: CGFloat(c.b.clamped(0, 1)), alpha: CGFloat(c.a.clamped(0, 1)))
    }
}
