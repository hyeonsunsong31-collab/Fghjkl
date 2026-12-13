import Foundation

// MARK: - The 3D space (Space3D/SceneController.swift's document side, FastCommandExecutor's design)
//
// The project document (SceneDocument) with the original's 100-step undo lives here, in the core; the
// app mirrors it into the Three.js projection. Every manipulation (voice, text, buttons, mouse, hands)
// goes through these methods, so all of them share undo and persistence as on the iPad. Meshes come
// from the original MeshGenerator (the same geometry), designs from the original DesignStudio, which
// asks the app's language model for parts through the reverse call `host.designer`.

extension HostState {
    /// One project: the document and its undo/redo stacks (SceneController's).
    final class SceneSlot: @unchecked Sendable {
        var document = SceneDocument()
        var undoStack: [SceneDocument] = []
        var redoStack: [SceneDocument] = []

        func checkpoint() {
            undoStack.append(document)
            if undoStack.count > 100 { undoStack.removeFirst() }
            redoStack.removeAll()
        }
    }

    struct SceneOpenParams: Codable { var file: String? }
    struct SceneOpenResult: Codable { var h: String; var document: SceneDocument; var loaded: Bool }
    struct SceneFileParams: Codable { var h: String; var file: String }
    struct SceneAddParams: Codable { var h: String; var shape: String; var color: String?; var count: Int?; var sizeFactor: Float?; var text: String? }
    struct SceneTargetParams: Codable { var h: String; var params: [String: String]? ; var count: Int? }
    struct SceneSelectParams: Codable { var h: String; var params: [String: String]?; var id: String?; var clear: Bool? }
    struct SceneMoveParams: Codable { var h: String; var params: [String: String]?; var direction: String; var amount: Float; var azimuth: Float }
    struct SceneScaleParams: Codable { var h: String; var params: [String: String]?; var factor: Float }
    struct SceneRotateParams: Codable { var h: String; var params: [String: String]?; var degrees: Float; var axis: String }
    struct SceneColorParams: Codable { var h: String; var params: [String: String]?; var color: String }
    /// A direct manipulation of one object (a drag, the wheel, a twist, a two-hand gesture).
    struct SceneTransformParams: Codable {
        var h: String; var id: String
        /// "drag" (position, kept on or above the floor), "scaleBy" (factor), "scaleTo" (scale), "rotateBy" (degrees about y),
        /// "rotationY" (absolute degrees about y).
        var kind: String
        var position: [Float]?; var factor: Float?; var scale: [Float]?; var degrees: Float?
    }
    struct SceneChange: Codable { var ok: Bool; var ids: [String]; var count: Int; var document: SceneDocument }
    struct SceneCompositeParams: Codable { var h: String; var spec: SpecDTO; var color: String?; var design: String? }
    struct SceneReplaceParams: Codable { var h: String; var id: String; var spec: SpecDTO; var design: String? }
    struct DesignTargetResult: Codable { var id: String?; var design: String? }

    /// ModelSpec as JSON (it is not Codable itself): parts with position/size/rotation as [x, y, z].
    struct SpecDTO: Codable {
        struct Part: Codable {
            var name: String; var shape: String; var position: [Float]; var size: [Float]; var rotation: [Float]
            var color: String; var material: String; var param: Float
        }
        var name: String
        var parts: [Part]

        init(_ s: ModelSpec) {
            name = s.name
            parts = s.parts.map { p in
                Part(name: p.name, shape: p.shape, position: [p.position.x, p.position.y, p.position.z], size: [p.size.x, p.size.y, p.size.z],
                     rotation: [p.rotation.x, p.rotation.y, p.rotation.z], color: p.color, material: p.material, param: p.param)
            }
        }

        var spec: ModelSpec {
            func v(_ a: [Float], _ d: Float = 0) -> SIMD3<Float> { SIMD3(a.count > 0 ? a[0] : d, a.count > 1 ? a[1] : d, a.count > 2 ? a[2] : d) }
            return ModelSpec(name: name, parts: parts.map { p in
                ModelSpec.Part(name: p.name, shape: p.shape, position: v(p.position), size: v(p.size, 0.1), rotation: v(p.rotation),
                               color: p.color, material: p.material, param: p.param)
            })
        }
    }

    /// What the language model returns for a design (GeneratedModelSpec): mirror and radial copies to expand.
    struct GeneratedSpecDTO: Codable {
        struct Part: Codable {
            var name: String; var shape: String
            var x: Double; var y: Double; var z: Double
            var width: Double; var height: Double; var depth: Double
            var rx: Double; var ry: Double; var rz: Double
            var color: String; var material: String
            var mirror: Int; var radial: Int
        }
        var name: String
        var parts: [Part]

        /// AppleFMDesigner.convert: the parts with their mirror and radial copies.
        var spec: ModelSpec {
            var out: [ModelSpec.Part] = []
            for g in parts {
                let part = ModelSpec.Part(name: g.name, shape: g.shape, position: SIMD3(Float(g.x), Float(g.y), Float(g.z)),
                                          size: SIMD3(Float(abs(g.width)), Float(abs(g.height)), Float(abs(g.depth))),
                                          rotation: SIMD3(Float(g.rx), Float(g.ry), Float(g.rz)), color: g.color.lowercased(), material: g.material)
                out += part.expanded(mirror: g.mirror > 0, radial: g.radial)
            }
            return ModelSpec(name: name, parts: out)
        }
    }

    struct MeshParams: Codable { var shape: String; var size: [Float]; var param: Float?; var segments: Int? }
    struct MeshResult: Codable { var positions: Blob; var normals: Blob; var uvs: Blob; var indices: Blob; var vertexCount: Int; var indexCount: Int }
    struct DefaultSizeParams: Codable { var shape: String }
    struct Vec3Result: Codable { var value: [Float] }

    struct DesignParams: Codable { var request: String; var description: String?; var korean: Bool }
    struct RefineParams: Codable { var request: String; var korean: Bool; var base: String }
    struct DesignResult: Codable {
        var spec: SpecDTO
        /// The brief to keep with the model (for later refinements), JSON.
        var design: String?
        /// What to say (DesignReport).
        var report: String
        var parts: Int
        /// Diagnostics: where the design came from and what is missing (no user words).
        var source: String; var subject: String; var unhandled: [String]
    }
    struct DesignerCall: Codable { var instructions: String; var prompt: String }

    private func sceneChange(_ slot: SceneSlot, ok: Bool = true, ids: [String] = [], count: Int = 0) -> SceneChange {
        SceneChange(ok: ok, ids: ids, count: count, document: slot.document)
    }

    func registerSpace() {
        // The project ----------------------------------------------------------------------------------
        rpc.on("scene.open") { [unowned self] (p: SceneOpenParams) -> SceneOpenResult in
            let slot = SceneSlot()
            var loaded = false
            if let file = p.file, let data = FileManager.default.contents(atPath: file),
               let doc = try? JSONDecoder().decode(SceneDocument.self, from: data) {
                slot.document = doc
                loaded = true
            }
            return SceneOpenResult(h: self.store("scene", slot).h, document: slot.document, loaded: loaded)
        }
        rpc.on("scene.document") { [unowned self] (p: FreeParams) -> SceneDocument in try self.get(p.h, SceneSlot.self).document }
        rpc.on("scene.save") { [unowned self] (p: SceneFileParams) -> Empty in
            let slot = try self.get(p.h, SceneSlot.self)
            let data = try JSONEncoder().encode(slot.document)
            try data.write(to: URL(fileURLWithPath: p.file), options: .atomic)
            return Empty()
        }
        rpc.on("scene.summary") { [unowned self] (p: FreeParams) -> StringResult in
            StringResult(value: try self.get(p.h, SceneSlot.self).document.summary())
        }

        // Commands (SceneController.create / clone / delete / clear / select / move / scale / rotate / recolor) --
        rpc.on("scene.add") { [unowned self] (p: SceneAddParams) -> SceneChange in
            let slot = try self.get(p.h, SceneSlot.self)
            slot.checkpoint()
            let size = MeshGenerator.defaultSize(for: p.shape) * (p.sizeFactor ?? 1)
            var ids: [String] = []
            for _ in 0..<max(1, min(p.count ?? 1, 30)) {
                ids.append(slot.document.add(shape: p.shape, color: p.color ?? "cyan", size: size, text: p.text).id)
            }
            return self.sceneChange(slot, ids: ids, count: ids.count)
        }
        rpc.on("scene.addComposite") { [unowned self] (p: SceneCompositeParams) -> SceneChange in
            let slot = try self.get(p.h, SceneSlot.self)
            slot.checkpoint()
            let obj = slot.document.addComposite(p.spec.spec, color: p.color, design: p.design)
            return self.sceneChange(slot, ids: [obj.id], count: 1)
        }
        rpc.on("scene.replaceDesign") { [unowned self] (p: SceneReplaceParams) -> SceneChange in
            let slot = try self.get(p.h, SceneSlot.self)
            slot.checkpoint()
            slot.document.replaceDesign(p.id, with: p.spec.spec, design: p.design)
            slot.document.selectedID = p.id
            return self.sceneChange(slot, ids: [p.id], count: 1)
        }
        rpc.on("scene.designTarget") { [unowned self] (p: FreeParams) -> DesignTargetResult in
            let doc = try self.get(p.h, SceneSlot.self).document
            // The selected design, else the most recent one.
            let target = (doc.selected?.design != nil ? doc.selected : nil) ?? doc.objects.last { $0.design != nil }
            return DesignTargetResult(id: target?.id, design: target?.design)
        }
        rpc.on("scene.clone") { [unowned self] (p: SceneTargetParams) -> SceneChange in
            let slot = try self.get(p.h, SceneSlot.self)
            let ids = slot.document.resolve(p.params ?? [:])
            guard !ids.isEmpty else { return self.sceneChange(slot, ok: false) }
            slot.checkpoint()
            let created = slot.document.clone(ids, count: p.count ?? 1)
            return self.sceneChange(slot, ids: created.map(\.id), count: created.count)
        }
        rpc.on("scene.delete") { [unowned self] (p: SceneTargetParams) -> SceneChange in
            let slot = try self.get(p.h, SceneSlot.self)
            let ids = slot.document.resolve(p.params ?? [:])
            guard !ids.isEmpty else { return self.sceneChange(slot, ok: false) }
            slot.checkpoint()
            slot.document.delete(ids)
            return self.sceneChange(slot, ids: ids, count: ids.count)
        }
        rpc.on("scene.clear") { [unowned self] (p: FreeParams) -> SceneChange in
            let slot = try self.get(p.h, SceneSlot.self)
            slot.checkpoint()
            slot.document.clear()
            return self.sceneChange(slot)
        }
        rpc.on("scene.select") { [unowned self] (p: SceneSelectParams) -> SceneChange in
            let slot = try self.get(p.h, SceneSlot.self)
            if p.clear == true { slot.document.selectedID = nil; return self.sceneChange(slot) }
            if let id = p.id {
                guard slot.document.index(of: id) != nil else { return self.sceneChange(slot, ok: false) }
                slot.document.selectedID = id
                return self.sceneChange(slot, ids: [id], count: 1)
            }
            guard let id = slot.document.resolve(p.params ?? [:]).first else { return self.sceneChange(slot, ok: false) }
            slot.document.selectedID = id
            return self.sceneChange(slot, ids: [id], count: 1)
        }
        rpc.on("scene.move") { [unowned self] (p: SceneMoveParams) -> SceneChange in
            let slot = try self.get(p.h, SceneSlot.self)
            let ids = slot.document.resolve(p.params ?? [:])
            guard !ids.isEmpty else { return self.sceneChange(slot, ok: false) }
            slot.checkpoint()
            // Camera-relative directions.
            let right = SIMD3<Float>(cos(p.azimuth), 0, -sin(p.azimuth))
            let forward = SIMD3<Float>(-sin(p.azimuth), 0, -cos(p.azimuth))
            let delta: SIMD3<Float>
            switch p.direction {
            case "left": delta = -right * p.amount
            case "right": delta = right * p.amount
            case "up": delta = SIMD3(0, p.amount, 0)
            case "down": delta = SIMD3(0, -p.amount, 0)
            case "forward": delta = -forward * p.amount
            default: delta = forward * p.amount
            }
            for id in ids { slot.document.update(id) { $0.position += delta } }
            return self.sceneChange(slot, ids: ids, count: ids.count)
        }
        rpc.on("scene.scale") { [unowned self] (p: SceneScaleParams) -> SceneChange in
            let slot = try self.get(p.h, SceneSlot.self)
            let ids = slot.document.resolve(p.params ?? [:])
            guard !ids.isEmpty else { return self.sceneChange(slot, ok: false) }
            slot.checkpoint()
            for id in ids {
                slot.document.update(id) { obj in
                    obj.scale = Self.clampScale(obj.scale * p.factor)
                    if obj.shape != "group" { obj.position.y = max(obj.position.y, obj.size.y * obj.scale.y / 2) }
                }
            }
            return self.sceneChange(slot, ids: ids, count: ids.count)
        }
        rpc.on("scene.rotate") { [unowned self] (p: SceneRotateParams) -> SceneChange in
            let slot = try self.get(p.h, SceneSlot.self)
            let ids = slot.document.resolve(p.params ?? [:])
            guard !ids.isEmpty else { return self.sceneChange(slot, ok: false) }
            slot.checkpoint()
            for id in ids {
                slot.document.update(id) { obj in
                    switch p.axis {
                    case "x": obj.rotation.x += p.degrees
                    case "z": obj.rotation.z += p.degrees
                    default: obj.rotation.y += p.degrees
                    }
                }
            }
            return self.sceneChange(slot, ids: ids, count: ids.count)
        }
        rpc.on("scene.recolor") { [unowned self] (p: SceneColorParams) -> SceneChange in
            let slot = try self.get(p.h, SceneSlot.self)
            let ids = slot.document.resolve(p.params ?? [:])
            guard !ids.isEmpty else { return self.sceneChange(slot, ok: false) }
            slot.checkpoint()
            for id in ids {
                slot.document.update(id) { obj in
                    obj.color = p.color
                    obj.parts = obj.parts?.map { var part = $0; part.color = p.color; return part }
                }
            }
            return self.sceneChange(slot, ids: ids, count: ids.count)
        }

        // Direct manipulation (pointer, touch, hands): the caller checkpoints once when it begins.
        rpc.on("scene.checkpoint") { [unowned self] (p: FreeParams) -> Empty in try self.get(p.h, SceneSlot.self).checkpoint(); return Empty() }
        rpc.on("scene.transform") { [unowned self] (p: SceneTransformParams) -> SceneChange in
            let slot = try self.get(p.h, SceneSlot.self)
            guard slot.document.index(of: p.id) != nil else { return self.sceneChange(slot, ok: false) }
            slot.document.update(p.id) { obj in
                switch p.kind {
                case "drag":
                    guard let a = p.position, a.count == 3 else { return }
                    var pos = SIMD3<Float>(a[0], a[1], a[2])
                    if obj.shape != "group" { pos.y = max(pos.y, obj.size.y * obj.scale.y / 2 - 0.001) } else { pos.y = max(pos.y, 0) }
                    obj.position = pos
                case "scaleBy":
                    obj.scale = Self.clampScale(obj.scale * (p.factor ?? 1))
                case "scaleTo":
                    if let s = p.scale, s.count == 3 { obj.scale = Self.clampScale(SIMD3(s[0], s[1], s[2])) }
                case "rotateBy":
                    obj.rotation.y += p.degrees ?? 0
                case "rotationY":
                    obj.rotation.y = p.degrees ?? obj.rotation.y
                default:
                    break
                }
            }
            return self.sceneChange(slot, ids: [p.id], count: 1)
        }
        rpc.on("scene.undo") { [unowned self] (p: FreeParams) -> SceneChange in
            let slot = try self.get(p.h, SceneSlot.self)
            guard let previous = slot.undoStack.popLast() else { return self.sceneChange(slot, ok: false) }
            slot.redoStack.append(slot.document)
            slot.document = previous
            return self.sceneChange(slot)
        }
        rpc.on("scene.redo") { [unowned self] (p: FreeParams) -> SceneChange in
            let slot = try self.get(p.h, SceneSlot.self)
            guard let next = slot.redoStack.popLast() else { return self.sceneChange(slot, ok: false) }
            slot.undoStack.append(slot.document)
            slot.document = next
            return self.sceneChange(slot)
        }
        rpc.on("scene.restore") { [unowned self] (p: SceneRestoreParams) -> SceneChange in
            let slot = try self.get(p.h, SceneSlot.self)
            guard let data = p.json.data(using: .utf8), let doc = try? JSONDecoder().decode(SceneDocument.self, from: data) else {
                return self.sceneChange(slot, ok: false)
            }
            slot.document = doc
            return self.sceneChange(slot)
        }

        // Export (SceneController.export: OBJ with every part placed as it stands) ---------------------
        rpc.on("scene.exportOBJ") { [unowned self] (p: SceneFileParams) -> CountResult in
            let doc = try self.get(p.h, SceneSlot.self).document
            var meshes: [(name: String, mesh: MeshData, transform: (SIMD3<Float>) -> SIMD3<Float>)] = []
            for obj in doc.objects {
                let objR = EulerRotation(degrees: obj.rotation)
                let objTransform: (SIMD3<Float>) -> SIMD3<Float> = { v in objR.apply(v * obj.scale) + obj.position }
                if let parts = obj.parts, !parts.isEmpty {
                    for part in parts {
                        let pr = EulerRotation(degrees: part.rotation)
                        let data = MeshGenerator.mesh(for: part.shape, size: part.size, param: part.param ?? 0, segments: 32)
                        meshes.append(("\(obj.name)_\(part.shape)", data, { v in objTransform(pr.apply(v * part.scale) + part.position) }))
                    }
                } else if obj.shape != "text" {
                    meshes.append((obj.name, MeshGenerator.mesh(for: obj.shape, size: obj.size, param: obj.param ?? 0, segments: 32), objTransform))
                }
            }
            try MeshGenerator.obj(meshes).write(to: URL(fileURLWithPath: p.file), atomically: true, encoding: .utf8)
            return CountResult(value: meshes.count)
        }

        // Meshes (MeshGenerator: the same geometry as the iPad's) ---------------------------------------
        rpc.on("mesh.generate", .pure) { (p: MeshParams) -> MeshResult in
            let size = SIMD3<Float>(p.size.count > 0 ? p.size[0] : 0.2, p.size.count > 1 ? p.size[1] : 0.2, p.size.count > 2 ? p.size[2] : 0.2)
            let m = MeshGenerator.mesh(for: p.shape, size: size, param: p.param ?? 0, segments: p.segments ?? 40)
            var positions: [Float] = [], normals: [Float] = [], uvs: [Float] = []
            positions.reserveCapacity(m.positions.count * 3)
            normals.reserveCapacity(m.normals.count * 3)
            uvs.reserveCapacity(m.uvs.count * 2)
            for v in m.positions { positions += [v.x, v.y, v.z] }
            for n in m.normals { normals += [n.x, n.y, n.z] }
            for t in m.uvs { uvs += [t.x, t.y] }
            return MeshResult(positions: Blob(floats: positions), normals: Blob(floats: normals), uvs: Blob(floats: uvs),
                              indices: Blob(uint32s: m.indices), vertexCount: m.positions.count, indexCount: m.indices.count)
        }
        rpc.on("mesh.defaultSize", .pure) { (p: DefaultSizeParams) -> Vec3Result in
            let s = MeshGenerator.defaultSize(for: p.shape)
            return Vec3Result(value: [s.x, s.y, s.z])
        }

        // Design (FastCommandExecutor.design / refine with DesignStudio) --------------------------------
        let designer: DesignStudio.Designer = { [weak rpc = self.rpc] prompt in
            guard let rpc else { return nil }
            do {
                let generated: GeneratedSpecDTO? = try await rpc.call("host.designer", DesignerCall(instructions: prompt.instructions, prompt: prompt.prompt))
                return generated?.spec
            } catch {
                return nil
            }
        }
        rpc.onAsync("design.design") { (p: DesignParams) -> DesignResult in
            var brief = DesignBrief.parse(p.request, description: p.description)
            brief.korean = p.korean
            let outcome = await DesignStudio.design(brief, designer: designer)
            return Self.designResult(outcome, design: Self.encode(brief), report: DesignReport.text(outcome))
        }
        rpc.onAsync("design.refine") { (p: RefineParams) -> DesignResult in
            guard let data = p.base.data(using: .utf8), let base = try? JSONDecoder().decode(DesignBrief.self, from: data) else {
                throw RPCError.invalid("no design to refine")
            }
            var edit = DesignBrief.parse(p.request)
            edit.korean = p.korean
            let lower = p.request.lowercased()
            let more = ["more", "extra", "another", "하나 더", "더 달", "더 추가", "추가"].contains { lower.contains($0) }
            let fewer = ["fewer", "less ", "덜", "줄여"].contains { lower.contains($0) }
            if more || fewer {
                // Relative counts ("two more legs") start from what the model has now.
                let used = DesignLibrary.design(base)?.counts ?? [:]
                for (component, n) in edit.counts {
                    let have = used[component] ?? base.counts[component] ?? 0
                    edit.counts[component] = Swift.max(0, fewer ? have - n : have + n)
                }
            }
            let refined = base.refined(by: edit)
            let outcome = await DesignStudio.design(refined, designer: designer)
            return Self.designResult(outcome, design: Self.encode(refined), report: DesignReport.changes(edit, outcome: outcome))
        }
    }

    struct SceneRestoreParams: Codable { var h: String; var json: String }

    static func clampScale(_ s: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(Swift.min(Swift.max(s.x, 0.05), 12), Swift.min(Swift.max(s.y, 0.05), 12), Swift.min(Swift.max(s.z, 0.05), 12))
    }

    static func encode(_ brief: DesignBrief) -> String? {
        (try? JSONEncoder().encode(brief)).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func designResult(_ o: DesignStudio.Outcome, design: String?, report: String) -> DesignResult {
        let subject: String = o.brief.subject.map { s in o.brief.variant.map { "\(s)/\($0)" } ?? s } ?? "unknown"
        return DesignResult(spec: SpecDTO(o.spec), design: design, report: report, parts: o.spec.parts.count,
                            source: o.source.rawValue, subject: subject, unhandled: o.unhandled)
    }
}

// MARK: - Hand gestures (Space3D/HandTrackingService.swift: the original HandGestureInterpreter)

extension HostState {
    struct GestureCreateParams: Codable { var mirrored: Bool? }
    struct GestureHandDTO: Codable {
        var thumbTip: Point2; var indexTip: Point2; var wrist: Point2; var middleMCP: Point2
        var confidence: Double; var chirality: String?
    }
    struct GestureProcessParams: Codable { var h: String; var hands: [GestureHandDTO]; var time: Double }
    /// One event: pointer / grabBegan / grabMoved / grabEnded (x, y), twoHandBegan, twoHandScale (value =
    /// ratio), twoHandRotate (value = radians), twoHandEnded, handsLost.
    struct GestureEventDTO: Codable { var kind: String; var x: Double?; var y: Double?; var value: Double? }

    func registerGesture() {
        rpc.on("gesture.create") { [unowned self] (p: GestureCreateParams) -> Handle in
            self.store("hands", Box(HandGestureInterpreter(mirrored: p.mirrored ?? true)))
        }
        rpc.on("gesture.process") { [unowned self] (p: GestureProcessParams) -> [GestureEventDTO] in
            let b = try self.box(p.h, HandGestureInterpreter.self)
            let hands = p.hands.map { d in
                HandLandmarks(thumbTip: d.thumbTip, indexTip: d.indexTip, wrist: d.wrist, middleMCP: d.middleMCP,
                              confidence: d.confidence, chirality: d.chirality)
            }
            return b.value.process(hands, time: p.time).map { e in
                switch e {
                case .pointer(let q): return GestureEventDTO(kind: "pointer", x: q.x, y: q.y)
                case .grabBegan(let q): return GestureEventDTO(kind: "grabBegan", x: q.x, y: q.y)
                case .grabMoved(let q): return GestureEventDTO(kind: "grabMoved", x: q.x, y: q.y)
                case .grabEnded(let q): return GestureEventDTO(kind: "grabEnded", x: q.x, y: q.y)
                case .twoHandBegan: return GestureEventDTO(kind: "twoHandBegan")
                case .twoHandScale(let r): return GestureEventDTO(kind: "twoHandScale", value: r)
                case .twoHandRotate(let a): return GestureEventDTO(kind: "twoHandRotate", value: a)
                case .twoHandEnded: return GestureEventDTO(kind: "twoHandEnded")
                case .handsLost: return GestureEventDTO(kind: "handsLost")
                }
            }
        }
    }
}
