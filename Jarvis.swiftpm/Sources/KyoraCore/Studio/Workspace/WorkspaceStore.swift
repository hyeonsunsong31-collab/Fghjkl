import Foundation

/// One adjustment or build request stacked on a workspace's product.
public struct WorkRequest: Codable, Identifiable, Equatable {
    public enum Status: String, Codable { case queued, running, done, failed, cancelled }

    public var id: String = UUID().uuidString
    public var text: String
    public var created = Date()
    public var status: Status = .queued
    /// What was done, or exactly what still fails.
    public var summary: String?
    /// Version produced by this request.
    public var version: Int?
    public var attempts = 0
    /// Verification results ("✓ no runtime errors", "✗ score never changes").
    public var checks: [String] = []
    public var korean = false
    public var started: Date?
    public var finished: Date?

    public init(id: String = UUID().uuidString, text: String, created: Date = Date(), status: Status = .queued, summary: String? = nil, version: Int? = nil, attempts: Int = 0, checks: [String] = [], korean: Bool = false, started: Date? = nil, finished: Date? = nil) {
        self.id = id
        self.text = text
        self.created = created
        self.status = status
        self.summary = summary
        self.version = version
        self.attempts = attempts
        self.checks = checks
        self.korean = korean
        self.started = started
        self.finished = finished
    }
}

public struct WorkVersion: Codable, Equatable {
    public var number: Int
    public var created: Date
    public var summary: String
    public var requestID: String?
    public var fileCount: Int
    public var bytes: Int

    public init(number: Int, created: Date, summary: String, requestID: String? = nil, fileCount: Int, bytes: Int) {
        self.number = number
        self.created = created
        self.summary = summary
        self.requestID = requestID
        self.fileCount = fileCount
        self.bytes = bytes
    }
}

/// What the workspace holds: kind, title, main file, how it was made.
public struct ProductInfo: Codable, Equatable {
    public var kind: String            // game, website, app, ai, tool, file, rom, program …
    public var title: String
    public var entry: String?          // main file, e.g. /index.html
    public var template: String?       // program library template, when one was used
    public var brief: String?          // JSON of the ProgramBrief (for adjustments)
    public var stack: String?          // html, javascript, python …
    public var origin: String?         // "generated", "imported: game.zip"

    public init(kind: String, title: String, entry: String? = nil, template: String? = nil, brief: String? = nil, stack: String? = nil, origin: String? = nil) {
        self.kind = kind
        self.title = title
        self.entry = entry
        self.template = template
        self.brief = brief
        self.stack = stack
        self.origin = origin
    }
}

public struct Workspace: Codable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var created = Date()
    public var updated = Date()
    public var product: ProductInfo?
    public var requests: [WorkRequest] = []
    public var versions: [WorkVersion] = []
    /// "self" (Kyora's own scripts) or "source" (Jarvis.swiftpm), else nil.
    public var special: String?

    public var pending: [WorkRequest] {
        requests.filter { (r: WorkRequest) -> Bool in r.isPending }
    }
    public var latestVersion: Int { versions.last?.number ?? 0 }

    public init(id: String, name: String, created: Date = Date(), updated: Date = Date(), product: ProductInfo? = nil, requests: [WorkRequest] = [], versions: [WorkVersion] = [], special: String? = nil) {
        self.id = id
        self.name = name
        self.created = created
        self.updated = updated
        self.product = product
        self.requests = requests
        self.versions = versions
        self.special = special
    }
}

/// Workspace slots: each has its own files, product, stacked requests and version history.
/// Layout: <root>/index.json, <root>/<id>/workspace.json, <root>/<id>/files/, <root>/<id>/versions/<n>/.
public final class WorkspaceStore {
    public let root: URL
    public private(set) var workspaces: [Workspace] = []
    public private(set) var activeID: String?
    /// Folders outside the store used as a workspace's files (Kyora's own source, granted by the user).
    public var externalRoots: [String: URL] = [:]
    private let fm = FileManager.default

    public init(root: URL) {
        self.root = root
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        load()
    }

    private struct Index: Codable {
        public var order: [String]
        public var active: String?
    }

    private func load() {
        let index = (try? Data(contentsOf: root.appendingPathComponent("index.json"))).flatMap { try? JSONDecoder().decode(Index.self, from: $0) }
        var found: [Workspace] = []
        let ids = index?.order ?? ((try? fm.contentsOfDirectory(atPath: root.path)) ?? []).sorted()
        for id in ids {
            let file = root.appendingPathComponent(id).appendingPathComponent("workspace.json")
            if let data = try? Data(contentsOf: file), var ws = try? decoder.decode(Workspace.self, from: data) {
                // A request that was running when the app stopped resumes as queued.
                for i in ws.requests.indices where ws.requests[i].status == .running { ws.requests[i].status = .queued }
                found.append(ws)
            }
        }
        workspaces = found
        activeID = index?.active.flatMap { id in found.contains { $0.id == id } ? id : nil } ?? found.first?.id
    }

    private var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    private var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    private func saveIndex() {
        let index = Index(order: workspaces.map(\.id), active: activeID)
        try? encoder.encode(index).write(to: root.appendingPathComponent("index.json"), options: .atomic)
    }

    public func save(_ ws: Workspace) {
        var w = ws
        w.updated = Date()
        if let i = workspaces.firstIndex(where: { $0.id == w.id }) { workspaces[i] = w } else { workspaces.append(w) }
        let dir = root.appendingPathComponent(w.id)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try? encoder.encode(w).write(to: dir.appendingPathComponent("workspace.json"), options: .atomic)
        saveIndex()
    }

    // MARK: Slots

    public var active: Workspace? { activeID.flatMap(workspace) }

    public func workspace(_ id: String) -> Workspace? { workspaces.first { $0.id == id } }

    /// Find by id or (fuzzy) name.
    public func find(_ nameOrID: String) -> Workspace? {
        let q = nameOrID.lowercased().trimmingCharacters(in: .whitespaces)
        if let w = workspaces.first(where: { $0.id == q || $0.name.lowercased() == q }) { return w }
        if let n = Int(q), n >= 1, n <= workspaces.count { return workspaces[n - 1] }
        return workspaces.first { $0.name.lowercased().contains(q) || q.contains($0.name.lowercased()) }
    }

    @discardableResult
    public func create(name: String, special: String? = nil) -> Workspace {
        let base = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var finalName = base.isEmpty ? "Workspace \(workspaces.count + 1)" : base
        var n = 2
        while workspaces.contains(where: { $0.name.lowercased() == finalName.lowercased() }) { finalName = "\(base) \(n)"; n += 1 }
        let slug = String(finalName.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }.prefix(24))
        let id = "\(slug)-\(UUID().uuidString.prefix(6).lowercased())"
        let ws = Workspace(id: id, name: finalName, special: special)
        save(ws)
        _ = files(id)
        activeID = id
        saveIndex()
        return ws
    }

    public func activate(_ id: String) {
        guard workspace(id) != nil else { return }
        activeID = id
        saveIndex()
    }

    public func rename(_ id: String, to name: String) {
        guard var ws = workspace(id) else { return }
        ws.name = name
        save(ws)
    }

    public func delete(_ id: String) {
        try? fm.removeItem(at: root.appendingPathComponent(id))
        workspaces.removeAll { $0.id == id }
        if activeID == id { activeID = workspaces.first?.id }
        saveIndex()
    }

    /// The workspace's files.
    public func files(_ id: String) -> SandboxFS {
        if let external = externalRoots[id] { return SandboxFS(root: external) }
        return SandboxFS(root: root.appendingPathComponent(id).appendingPathComponent("files"))
    }

    // MARK: Requests

    @discardableResult
    public func enqueue(_ text: String, in id: String, korean: Bool) -> WorkRequest? {
        guard var ws = workspace(id) else { return nil }
        let r = WorkRequest(text: text, korean: korean)
        ws.requests.append(r)
        save(ws)
        return r
    }

    public func update(_ request: WorkRequest, in id: String) {
        guard var ws = workspace(id), let i = ws.requests.firstIndex(where: { $0.id == request.id }) else { return }
        ws.requests[i] = request
        save(ws)
    }

    public func nextQueued(in id: String) -> WorkRequest? { workspace(id)?.requests.first { $0.status == .queued } }

    public func setProduct(_ product: ProductInfo?, in id: String) {
        guard var ws = workspace(id) else { return }
        ws.product = product
        save(ws)
    }

    // MARK: Versions

    private func versionsDir(_ id: String) -> URL { root.appendingPathComponent(id).appendingPathComponent("versions") }

    /// Snapshot the current files as a new version (APFS clones make this cheap on the device).
    @discardableResult
    public func snapshot(_ id: String, summary: String, requestID: String? = nil) throws -> WorkVersion {
        guard var ws = workspace(id) else { throw SandboxError.notFound(id) }
        let number = ws.latestVersion + 1
        let dest = versionsDir(id).appendingPathComponent(String(number))
        try fm.createDirectory(at: versionsDir(id), withIntermediateDirectories: true)
        if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
        let source = files(id)
        try fm.copyItem(at: source.root, to: dest)
        let paths = source.walk()
        let bytes = paths.reduce(0) { $0 + ((try? source.read($1).count) ?? 0) }
        let v = WorkVersion(number: number, created: Date(), summary: summary, requestID: requestID, fileCount: paths.count, bytes: bytes)
        ws.versions.append(v)
        save(ws)
        return v
    }

    public func versionFiles(_ id: String, _ number: Int) -> SandboxFS? {
        let dir = versionsDir(id).appendingPathComponent(String(number))
        return fm.fileExists(atPath: dir.path) ? SandboxFS(root: dir) : nil
    }

    /// Put the files of an earlier version back (the current files become a new version first).
    public func restore(_ id: String, version number: Int) throws {
        guard let snapshotFS = versionFiles(id, number) else { throw SandboxError.notFound("version \(number)") }
        try snapshot(id, summary: "before restoring version \(number)")
        let current = files(id)
        for entry in (try? current.list("/", hidden: true)) ?? [] { try? current.remove(entry.path, recursive: true) }
        for path in snapshotFS.walk(hidden: true) { try current.write(path, try snapshotFS.read(path)) }
        try snapshot(id, summary: "restored version \(number)")
    }

    /// What changed between two versions (0 = current files).
    public func changes(_ id: String, from a: Int, to b: Int = 0, diffs: Bool = true) -> String {
        guard let left = a == 0 ? files(id) : versionFiles(id, a), let right = b == 0 ? files(id) : versionFiles(id, b) else { return "unknown version" }
        let l = Set(left.walk()), r = Set(right.walk())
        var out: [String] = []
        for p in r.subtracting(l).sorted() { out.append("+ added \(p)") }
        for p in l.subtracting(r).sorted() { out.append("- removed \(p)") }
        for p in l.intersection(r).sorted() {
            guard let x = try? left.read(p), let y = try? right.read(p), x != y else { continue }
            if diffs, let tx = TextSniffer.decode(x), let ty = TextSniffer.decode(y) {
                out.append(TextDiff.unified(tx, ty, oldName: "v\(a)\(p)", newName: (b == 0 ? "now" : "v\(b)") + p))
            } else {
                out.append("~ changed \(p) (\(x.count) → \(y.count) bytes)")
            }
        }
        return out.isEmpty ? "no differences" : out.joined(separator: "\n")
    }

    // MARK: Import

    /// Bring a file into a workspace; archives can be unpacked into a folder.
    @discardableResult
    public func importFile(named name: String, data: [UInt8], into id: String, unpack: Bool = false) throws -> [String] {
        let fs = files(id)
        let clean = Packager.sanitizedName((name as NSString).lastPathComponent)
        if unpack, let items = try? FormatConverter.unpack(data, filename: clean), !items.isEmpty {
            let folder = FormatConverter.baseName(clean)
            for item in items { try fs.write("/\(folder)/\(item.path)", item.data) }
            return items.map { "/\(folder)/\($0.path)" }
        }
        try fs.write("/" + clean, data)
        return ["/" + clean]
    }
}

extension WorkRequest {
    /// Still to do: waiting or running. (A switch: comparing enums with `==` and dot-members is
    /// slow to type-check under Swift Playground's memory limit.)
    public var isPending: Bool {
        switch status {
        case .queued, .running: return true
        default: return false
        }
    }

    /// Done or failed.
    public var isFinished: Bool {
        switch status {
        case .done, .failed: return true
        default: return false
        }
    }
}
