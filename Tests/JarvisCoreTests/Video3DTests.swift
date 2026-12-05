import XCTest
@testable import JarvisCore

final class Video3DTests: XCTestCase {
    private func plan(_ text: String, style: VideoBrief.Style, seconds: Double = 6) -> VideoPlan {
        var brief = VideoBrief.parse(text)
        brief.style = style
        brief.seconds = seconds
        return VideoPlanner.plan(brief)
    }

    func testEveryKindHasAWellFormedRig() {
        for (n, kind) in VideoRenderTests.kinds.enumerated() {
            let rig: VideoRig = VideoRigs.rig(kind: kind, color: "#3A78E0", accent: "#F2C14E", seed: UInt64(n))
            XCTAssertGreaterThan(rig.parts.count, 2, "\(kind) has almost no parts")
            XCTAssertEqual(rig.parts.count, rig.partJoints.count, "\(kind) joints per part")
            let names: Set<String> = Set(rig.joints.map { $0.name })
            for j in rig.partJoints { XCTAssertTrue(names.contains(j), "\(kind): part hangs from unknown joint \(j)") }
            for p in rig.parts {
                XCTAssertTrue(p.size.x > 0 && p.size.y > 0 && p.size.z > 0, "\(kind) part \(p.name) has no size")
                XCTAssertTrue(p.position.x.isFinite && p.position.y.isFinite && p.position.z.isFinite, "\(kind) part \(p.name) position")
                XCTAssertTrue(p.color.hasPrefix("#") && p.color.count == 7, "\(kind) part \(p.name) colour \(p.color)")
            }
            let info: VideoKinds.Info = VideoKinds.info(kind)
            let b = rig.bounds
            // Standing on the ground and about the size of its kind.
            XCTAssertEqual(Double(b.min.y), 0, accuracy: Double(rig.height) * 0.06 + 0.01, "\(kind) floats or sinks")
            let heightRatio: Double = Double(rig.height) / info.height
            let lengthRatio: Double = Double(rig.length) / info.length
            XCTAssertTrue((heightRatio > 0.85 && heightRatio < 1.15) || (lengthRatio > 0.7 && lengthRatio < 1.7),
                          "\(kind) is \(rig.height) m tall and \(rig.length) m long; expected about \(info.height) by \(info.length)")
            // Faces +x: the front half holds the head or nose for creatures.
            let animals: Set<String> = ["cat", "dog", "fox", "bear", "rabbit", "horse", "unicorn", "dinosaur", "dragon", "bird", "turtle"]
            if let head = rig.parts.first(where: { $0.name == "head" }), animals.contains(kind) {
                XCTAssertGreaterThan(head.position.x, (b.min.x + b.max.x) / 2 - 0.05 * rig.length, "\(kind) head is at the back")
            }
        }
    }

    func testEulerMatrixMatchesThePartConvention() {
        var rng = VideoRandom(5)
        for _ in 0..<40 {
            let angles = SIMD3<Float>(Float(rng.range(-180, 180)), Float(rng.range(-180, 180)), Float(rng.range(-180, 180)))
            let v = SIMD3<Float>(Float(rng.range(-1, 1)), Float(rng.range(-1, 1)), Float(rng.range(-1, 1)))
            let a: SIMD3<Float> = EulerRotation(degrees: angles).apply(v)
            let b: SIMD3<Float> = RigMatrix.euler(degrees: angles).direction(v)
            XCTAssertEqual(a.x, b.x, accuracy: 1e-4)
            XCTAssertEqual(a.y, b.y, accuracy: 1e-4)
            XCTAssertEqual(a.z, b.z, accuracy: 1e-4)
        }
        // Normals stay perpendicular to surfaces under squash.
        let m: RigMatrix = RigMatrix.scale(SIMD3(1, 0.5, 2)).times(RigMatrix.rotation(axis: SIMD3(0, 1, 0), angle: 0.7))
        let tangent: SIMD3<Float> = m.direction(SIMD3(1, 0, 0))
        let normal: SIMD3<Float> = m.normal(SIMD3(0, 0, 1))
        XCTAssertEqual(tangent.x * normal.x + tangent.y * normal.y + tangent.z * normal.z, 0, accuracy: 1e-5)
    }

    func testJointsMoveWithTheGait() {
        let dog: VideoRig = VideoRigs.rig(kind: "dog", color: "#8B5A3C", accent: "#F4F4F0")
        var pose = ActorPose(position: P3.zero, velocity: P3(1, 0, 0), heading: Double.pi / 2, facingRight: true, phase: 0, travelled: 0, bob: 0,
                             squash: 1, lean: 0, spin: 0, flap: 0, growth: 1, visible: true, speed: 1)
        pose.phase = 0.25
        let a = VideoRigs.jointAngles(dog, pose: pose, action: "walk", time: 1)
        pose.phase = 0.75
        let b = VideoRigs.jointAngles(dog, pose: pose, action: "walk", time: 1)
        let legA: Float = a["legFL"]?.angle ?? 0
        let legB: Float = b["legFL"]?.angle ?? 0
        XCTAssertGreaterThan(Swift.abs(legA - legB), 0.3, "front leg does not swing")
        // Diagonal legs move together, side pairs against each other.
        XCTAssertEqual(a["legFL"]?.angle ?? 0, a["legBR"]?.angle ?? 1, accuracy: 1e-4)
        XCTAssertEqual(a["legFL"]?.angle ?? 0, -(a["legFR"]?.angle ?? 0), accuracy: 1e-4)

        // Wheels roll by distance over radius.
        let car: VideoRig = VideoRigs.rig(kind: "car", color: "#E8413B", accent: "#26262B")
        XCTAssertTrue(car.joints.contains { $0.role == .wheel }, "the car has no wheels to turn")
        pose.travelled = 3
        let rolling = VideoRigs.jointAngles(car, pose: pose, action: "drive", time: 1)
        let wheel: VideoRig.Joint = car.joints.first { $0.role == .wheel }!
        let expected: Float = -3 / wheel.pivot.y
        XCTAssertEqual(rolling[wheel.name]?.angle ?? 0, expected, accuracy: 0.01)

        // A helicopter's rotor turns about a vertical axis through its middle.
        let heli: VideoRig = VideoRigs.rig(kind: "helicopter", color: "#F2C14E", accent: "#26262B")
        let rotor: VideoRig.Joint? = heli.joints.first { $0.role == .rotor }
        XCTAssertNotNil(rotor)
        XCTAssertEqual(rotor?.axis.y ?? 0, 1, accuracy: 1e-6)
        XCTAssertEqual(Double(rotor?.pivot.z ?? 9), 0, accuracy: Double(heli.height) * 0.1, "rotor pivot off the centre line")
    }

    func testPartTransformsPlaceTheActorFacingItsWay() {
        let p: VideoPlan = plan("a dog running in a park", style: .toon3D)
        let frame = VideoFrame.make(p, at: p.duration * 0.4)
        guard let actor = frame.actors.first(where: { $0.track.kind == "dog" }) else { return XCTFail("no dog") }
        let rig: VideoRig = VideoRigs.rig(for: actor.track)
        let ms: [RigMatrix] = VideoRigs.partTransforms(rig, track: actor.track, pose: actor.pose, time: frame.local)
        XCTAssertEqual(ms.count, rig.parts.count)
        guard let head = rig.parts.firstIndex(where: { $0.name == "head" }), let tail = rig.parts.firstIndex(where: { $0.name == "tail" }) else {
            return XCTFail("dog without head or tail")
        }
        let h: SIMD3<Float> = ms[head].translation
        let t: SIMD3<Float> = ms[tail].translation
        let heading = SIMD2<Float>(Float(sin(actor.pose.heading)), Float(cos(actor.pose.heading)))
        let along: Float = (h.x - t.x) * heading.x + (h.z - t.z) * heading.y
        XCTAssertGreaterThan(along, 0, "the dog runs backwards")
        let centre = SIMD3<Float>(Float(actor.pose.position.x), Float(actor.pose.position.y), Float(actor.pose.position.z))
        let d: SIMD3<Float> = h - centre
        XCTAssertLessThan((d.x * d.x + d.z * d.z).squareRoot(), Float(VideoKinds.info("dog").length * actor.track.scale) * 1.5, "head far from the dog")
    }

    func testEverySettingBuildsA3DSet() {
        for setting in VideoRenderTests.settings {
            var brief = VideoBrief.parse(setting == "space" ? "a rocket flying in space" : "a cat walking")
            brief.setting = setting
            brief.style = .toon3D
            brief.seconds = 5
            let p: VideoPlan = VideoPlanner.plan(brief)
            let scene: Scene3D = VideoScene3D.build(p, shot: 0)
            let noGround: Set<String> = ["ocean", "sky", "space"]
            XCTAssertEqual(scene.terrain == nil, noGround.contains(setting), "\(setting) ground")
            if let t = scene.terrain {
                XCTAssertEqual(t.heights.count, t.columns * t.rows)
                XCTAssertTrue(t.heights.allSatisfy { $0.isFinite }, "\(setting) heights")
                // Characters walk on flat ground.
                for actor in p.shots[0].actors {
                    for k in actor.keys where k.position.y < 0.01 {
                        let h: Float = t.height(x: Float(k.position.x), z: Float(k.position.z))
                        XCTAssertEqual(Double(h), 0, accuracy: 0.05, "\(setting): bump of \(h) m under the path")
                    }
                }
                let mesh: MeshData = t.mesh()
                XCTAssertEqual(mesh.positions.count, t.colors.count)
                XCTAssertEqual(mesh.indices.count, (t.columns - 1) * (t.rows - 1) * 6)
            }
            if !["ocean", "space"].contains(setting) {
                XCTAssertFalse(scene.props.isEmpty, "\(setting) has no scenery")
            }
            for prop in scene.props {
                XCTAssertFalse(prop.parts.isEmpty)
                let at: SIMD3<Float> = prop.transform.translation
                XCTAssertTrue(at.x.isFinite && at.y.isFinite && at.z.isFinite)
            }
        }
    }

    func testCameraKeepsTheLeadInView() {
        for (text, style) in [("a red car racing a blue car in the city", VideoBrief.Style.toon3D), ("a cat chasing a ball in a meadow", .hd2D),
                              ("a fish swimming underwater", .realistic), ("a knight fighting a dragon at the castle", .toon3D),
                              ("a bird flying in the sky", .realistic)] {
            let p: VideoPlan = plan(text, style: style, seconds: 8)
            var seen: Int = 0
            var total: Int = 0
            for k in 0..<12 {
                let frame = VideoFrame.make(p, at: p.duration * (Double(k) + 0.5) / 12)
                guard let lead = frame.lead else { continue }
                let scene: Scene3D = VideoScene3D.build(p, shot: frame.shotIndex)
                let cam: Camera3D = VideoCamera3D.camera(frame, terrain: scene.terrain, style: style)
                let feet = SIMD3<Float>(Float(lead.pose.position.x), Float(lead.pose.position.y + VideoKinds.height(lead.track) * 0.5),
                                        Float(lead.pose.position.z))
                total += 1
                if let s = cam.project(feet, width: 320, height: 180), s.x > 0, s.x < 320, s.y > 0, s.y < 180 { seen += 1 }
                if let t = scene.terrain {
                    XCTAssertGreaterThan(cam.eye.y, t.height(x: cam.eye.x, z: cam.eye.z), "\(text): camera under the ground")
                }
            }
            XCTAssertGreaterThanOrEqual(Double(seen), Double(total) * 0.8, "\(text): lead out of view in \(total - seen) of \(total) frames")
        }
    }

    /// Distinct colours on a grid.
    private func variety(_ img: PixelImage) -> Int {
        var seen: Set<UInt32> = []
        for y in stride(from: 0, to: img.height, by: 2) {
            for x in stride(from: 0, to: img.width, by: 2) {
                let p = img.pixel(x, y)
                seen.insert(UInt32(p.r >> 3) << 10 | UInt32(p.g >> 3) << 5 | UInt32(p.b >> 3))
            }
        }
        return seen.count
    }

    func testSoftRendererDrawsEvery3DStyle() {
        for (text, style) in [("a dog chasing a ball in a meadow", VideoBrief.Style.toon3D), ("a horse running on the beach", .realistic),
                              ("a cat walking in a forest", .hd2D), ("a rocket flying in space at night", .toon3D)] {
            let p: VideoPlan = plan(text, style: style, seconds: 5)
            let renderer = SoftVideoRenderer(plan: p, width: 160, height: 90, segments: 10)
            let a: PixelImage = renderer.render(at: 1.0)
            let b: PixelImage = renderer.render(at: 1.6)
            XCTAssertGreaterThan(variety(a), 25, "\(style) \(text): flat picture")
            XCTAssertNotEqual(a, b, "\(style) \(text): nothing moves")
            XCTAssertEqual(renderer.render(at: 1.0), a, "\(style) \(text): the same moment must render the same")
            // The lead is drawn where the camera puts it (not sky, not empty ground only).
            let frame = VideoFrame.make(p, at: 1.0)
            if let lead = frame.lead {
                let scene: Scene3D = VideoScene3D.build(p, shot: frame.shotIndex)
                let cam: Camera3D = VideoCamera3D.camera(frame, terrain: scene.terrain, style: style)
                let mid = SIMD3<Float>(Float(lead.pose.position.x), Float(lead.pose.position.y + lead.pose.bob + VideoKinds.height(lead.track) * 0.45),
                                       Float(lead.pose.position.z))
                if let s = cam.project(mid, width: 160, height: 90), s.x > 8, s.x < 152, s.y > 8, s.y < 82 {
                    // Compare a frame with the actors to one without them around the lead.
                    var empty = p
                    for i in 0..<empty.shots.count { empty.shots[i].actors = [] }
                    let bare: PixelImage = SoftVideoRenderer(plan: empty, width: 160, height: 90, segments: 10).render(at: 1.0)
                    var changed: Int = 0
                    for y in Swift.max(Int(s.y) - 6, 0)..<Swift.min(Int(s.y) + 6, 90) {
                        for x in Swift.max(Int(s.x) - 6, 0)..<Swift.min(Int(s.x) + 6, 160) where a.pixel(x, y) != bare.pixel(x, y) { changed += 1 }
                    }
                    XCTAssertGreaterThan(changed, 6, "\(style) \(text): the lead is not drawn where it stands")
                }
            }
        }
    }
}
