import Foundation

/// One object in the 3D project space.
public struct SceneObject: Codable, Identifiable, Equatable {
    public var id: String = UUID().uuidString
    public var shape: String
    public var name: String
    public var color: String
    public var position: SIMD3<Float>
    /// Euler angles in degrees (x, y, z).
    public var rotation: SIMD3<Float> = .zero
    public var scale: SIMD3<Float> = SIMD3(1, 1, 1)
    /// Base size in metres (before scale).
    public var size: SIMD3<Float>
    public var text: String?
    /// Composite models (designed objects) keep their primitive parts here (positions relative to the object).
    public var parts: [SceneObject]?
    public var createdAt: Date = Date()
    /// Surface material ("paint", "metal", "glass", "emissive", …); nil = default hologram look.
    public var material: String?
    /// Shape-specific detail (see `MeshGenerator`).
    public var param: Float?
    /// The design brief (JSON) a composite was made from, so later requests can refine it.
    public var design: String?

    public var isComposite: Bool { !(parts ?? []).isEmpty }

    /// Widest horizontal extent (metres, after scale), used for spacing.
    public var footprint: Float { max(size.x * scale.x, size.z * scale.z, 0.1) }
    /// Radius of the floor circle the object occupies.
    public var clearance: Float { footprint / 2 }

    public init(id: String = UUID().uuidString, shape: String, name: String, color: String, position: SIMD3<Float>, rotation: SIMD3<Float> = .zero, scale: SIMD3<Float> = SIMD3(1, 1, 1), size: SIMD3<Float>, text: String? = nil, parts: [SceneObject]? = nil, createdAt: Date = Date(), material: String? = nil, param: Float? = nil, design: String? = nil) {
        self.id = id
        self.shape = shape
        self.name = name
        self.color = color
        self.position = position
        self.rotation = rotation
        self.scale = scale
        self.size = size
        self.text = text
        self.parts = parts
        self.createdAt = createdAt
        self.material = material
        self.param = param
        self.design = design
    }
}

/// The complete, persistable project (the 3D workspace that replaces the wallpaper).
public struct SceneDocument: Codable, Equatable {
    public var name: String = "Project"
    public var objects: [SceneObject] = []
    public var selectedID: String?
    public var updatedAt: Date = Date()

    public var selected: SceneObject? { objects.first { $0.id == selectedID } }

    public func index(of id: String) -> Int? { objects.firstIndex { $0.id == id } }

    /// Gap kept between neighbouring objects on the floor.
    public static let spacingGap: Float = 0.05

    /// True when a floor circle of radius `clearance` at `p` touches no existing object.
    public func isFree(_ p: SIMD3<Float>, clearance: Float, ignoring: Set<String> = []) -> Bool {
        for o in objects where !ignoring.contains(o.id) {
            let dx = p.x - o.position.x, dz = p.z - o.position.z
            let minimum = clearance + o.clearance + Self.spacingGap
            if dx * dx + dz * dz < minimum * minimum { return false }
        }
        return true
    }

    /// Next free spot on the floor: rows across the workspace (front row first), filled
    /// from the centre outwards (centre, right, left, …), spaced so nothing overlaps.
    public func nextPosition(for size: SIMD3<Float>) -> SIMD3<Float> {
        let r = max(size.x, size.z, 0.1) / 2
        let pitch = 2 * r + Self.spacingGap * 1.6
        let rowPitch = max(0.3, pitch)
        let slots = max(1, Int((1.0 / pitch).rounded(.down)))
        for row in 0..<16 {
            let z = -0.1 - Float(row) * rowPitch
            for k in 0...(slots * 2) {
                let index = Float((k + 1) / 2) * (k % 2 == 0 ? -1 : 1) // 0, +1, -1, +2, -2 …
                let p = SIMD3(index * pitch, size.y / 2, z)
                if isFree(p, clearance: r) { return p }
            }
        }
        return SIMD3(0, size.y / 2, -0.1 - 16 * rowPitch - 0.3 * Float(objects.count))
    }

    /// Nearest free spot to `origin`, trying the preferred direction first, then right,
    /// left, behind and in front, at growing multiples of `step`.
    public func freeSpot(near origin: SIMD3<Float>, clearance: Float, step: Float, preferred: SIMD3<Float>? = nil) -> SIMD3<Float> {
        var directions: [SIMD3<Float>] = [SIMD3(1, 0, 0), SIMD3(-1, 0, 0), SIMD3(0, 0, -1), SIMD3(0, 0, 1)]
        if let d = preferred, d.x * d.x + d.z * d.z > 1e-6 {
            let n = (d.x * d.x + d.z * d.z).squareRoot()
            directions.insert(SIMD3(d.x / n, 0, d.z / n), at: 0)
        }
        for multiple in 1...16 {
            for d in directions {
                let p = origin + d * step * Float(multiple)
                if isFree(p, clearance: clearance) { return p }
            }
        }
        return origin + SIMD3(step * 17, 0, 0)
    }

    // MARK: Mutations

    @discardableResult
    public mutating func add(shape: String, color: String, size: SIMD3<Float>, text: String? = nil, name: String? = nil) -> SceneObject {
        let obj = SceneObject(shape: shape, name: name ?? shape.capitalized, color: color,
                              position: nextPosition(for: size), size: size, text: text)
        objects.append(obj)
        selectedID = obj.id
        updatedAt = Date()
        return obj
    }

    @discardableResult
    public mutating func addComposite(_ spec: ModelSpec, color override: String? = nil, design: String? = nil) -> SceneObject {
        let s = spec.sanitized().grounded()
        let parts = s.parts.map { p in
            SceneObject(shape: p.shape, name: p.name, color: override ?? p.color, position: p.position, rotation: p.rotation,
                        size: p.size, material: p.material, param: p.param)
        }
        let extent = parts.isEmpty ? SIMD3<Float>(0.3, 0.3, 0.3) : s.extent
        var obj = SceneObject(shape: "group", name: s.name, color: override ?? Self.dominantColor(s), position: .zero, size: extent, parts: parts)
        obj.design = design
        // A three-quarter view shows a designed object far better than a straight-on one.
        obj.rotation = SIMD3(0, -32, 0)
        let spot = nextPosition(for: extent)
        obj.position = SIMD3(spot.x, 0, spot.z)
        objects.append(obj)
        selectedID = obj.id
        updatedAt = Date()
        return obj
    }

    /// Replace a composite's parts with a refined design, keeping where it stands.
    public mutating func replaceDesign(_ id: String, with spec: ModelSpec, design: String?) {
        let s = spec.sanitized().grounded()
        update(id) { obj in
            obj.parts = s.parts.map { p in
                SceneObject(shape: p.shape, name: p.name, color: p.color, position: p.position, rotation: p.rotation,
                            size: p.size, material: p.material, param: p.param)
            }
            obj.size = s.extent
            obj.name = s.name
            obj.color = Self.dominantColor(s)
            obj.design = design
        }
    }

    /// The colour covering most of a model (by volume), used to refer to it ("the red car").
    public static func dominantColor(_ spec: ModelSpec) -> String {
        var weight: [String: Float] = [:]
        for p in spec.parts where p.material != "glass" && p.material != "emissive" {
            weight[p.color, default: 0] += p.size.x * p.size.y * p.size.z
        }
        return weight.max { $0.value < $1.value }?.key ?? "cyan"
    }

    /// Duplicate objects `count` times, each placed in the nearest free spot beside the previous copy.
    public mutating func clone(_ ids: [String], count: Int) -> [SceneObject] {
        var created: [SceneObject] = []
        for id in ids {
            guard let original = objects.first(where: { $0.id == id }) else { continue }
            var previous = original
            for _ in 0..<max(1, min(count, 50)) {
                var copy = previous
                copy.id = UUID().uuidString
                copy.createdAt = Date()
                // Keep going in the direction of the previous copy; never overlap anything.
                let heading = previous.id == original.id ? nil : previous.position - original.position
                copy.position = freeSpot(near: previous.position, clearance: previous.clearance,
                                         step: previous.footprint + Self.spacingGap * 1.6, preferred: heading)
                copy.parts = copy.parts?.map { var p = $0; p.id = UUID().uuidString; return p }
                objects.append(copy)
                created.append(copy)
                previous = copy
            }
        }
        if let last = created.last { selectedID = last.id }
        updatedAt = Date()
        return created
    }

    public mutating func delete(_ ids: [String]) {
        objects.removeAll { ids.contains($0.id) }
        if let s = selectedID, ids.contains(s) { selectedID = objects.last?.id }
        updatedAt = Date()
    }

    public mutating func update(_ id: String, _ change: (inout SceneObject) -> Void) {
        guard let i = index(of: id) else { return }
        change(&objects[i])
        updatedAt = Date()
    }

    public mutating func clear() {
        objects.removeAll()
        selectedID = nil
        updatedAt = Date()
    }

    // MARK: Reference resolution ("it", "the red cube", "the second sphere", "all cubes")

    public func resolve(_ params: [String: String]) -> [String] {
        var candidates = objects
        if let shape = params["targetShape"] {
            candidates = candidates.filter { $0.shape == shape || ($0.parts?.contains { $0.shape == shape } ?? false) && $0.shape == "group" }
        }
        if let color = params["targetColor"] { candidates = candidates.filter { $0.color == color } }
        let hasDescriptor = params["targetShape"] != nil || params["targetColor"] != nil
        if params["scope"] == "all" { return candidates.map(\.id) }
        if let ordinal = params["ordinal"] {
            let pool = hasDescriptor ? candidates : objects
            if ordinal == "last" { return pool.last.map { [$0.id] } ?? [] }
            if let n = Int(ordinal), n >= 1, n <= pool.count { return [pool[n - 1].id] }
            return []
        }
        if hasDescriptor {
            // Prefer the selected object if it matches, otherwise the most recent match.
            if let sel = selectedID, candidates.contains(where: { $0.id == sel }) { return [sel] }
            return candidates.last.map { [$0.id] } ?? []
        }
        if let sel = selectedID, objects.contains(where: { $0.id == sel }) { return [sel] }
        return objects.last.map { [$0.id] } ?? []
    }

    /// Short textual description of the scene for the language model's context.
    public func summary(limit: Int = 12) -> String {
        guard !objects.isEmpty else { return "The 3D workspace is empty." }
        // A loop, not a multi-statement closure (Swift Playground's type-checker memory limit).
        var items: [String] = []
        var number: Int = 0
        for o in objects.suffix(limit) {
            number += 1
            let sel: String = o.id == selectedID ? " (selected)" : ""
            let what: String = o.shape == "group" ? o.name : o.shape
            items.append("\(number). \(o.color) \(what)\(sel)")
        }
        return "3D workspace objects: " + items.joined(separator: "; ")
    }

    public init(name: String = "Project", objects: [SceneObject] = [], selectedID: String? = nil, updatedAt: Date = Date()) {
        self.name = name
        self.objects = objects
        self.selectedID = selectedID
        self.updatedAt = updatedAt
    }
}
