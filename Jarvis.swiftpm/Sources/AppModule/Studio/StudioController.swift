import KyoraCore
import Observation
import SwiftUI
import UIKit
import os

/// The local development studio inside Kyora: workspace slots, each with its own files,
/// stacked requests, versions and a terminal (the Kyora shell). Requests build or adjust the
/// workspace's product; web products get a preview and a link, file products a file to share.
@MainActor
final class StudioController {
    static let shared = StudioController()

    struct TerminalLine: Identifiable, Equatable {
        enum Kind: Equatable { case input, output, error, info }
        let id = UUID()
        var text: String
        var kind: Kind
    }

    /// A finished file the user can save or send.
    struct Delivery: Identifiable, Equatable {
        let id = UUID()
        var url: URL
        var title: String
    }

    let store: WorkspaceStore
    private(set) var workspaces: [Workspace] {
        get { access(keyPath: \.workspaces); return _workspaces }
        set { withMutation(keyPath: \.workspaces) { _workspaces = newValue } }
    }
    private var _workspaces: [Workspace] = []
    private(set) var activeID: String? {
        get { access(keyPath: \.activeID); return _activeID }
        set { withMutation(keyPath: \.activeID) { _activeID = newValue } }
    }
    private var _activeID: String?
    private(set) var lines: [TerminalLine] {
        get { access(keyPath: \.lines); return _lines }
        set { withMutation(keyPath: \.lines) { _lines = newValue } }
    }
    private var _lines: [TerminalLine] = []
    private(set) var fileList: [String] {
        get { access(keyPath: \.fileList); return _fileList }
        set { withMutation(keyPath: \.fileList) { _fileList = newValue } }
    }
    private var _fileList: [String] = []
    private(set) var busy: Bool {
        get { access(keyPath: \.busy); return _busy }
        set { withMutation(keyPath: \.busy) { _busy = newValue } }
    }
    private var _busy: Bool = false
    /// The web product shown in the preview tab.
    var previewURL: URL? {
        get { access(keyPath: \.previewURL); return _previewURL }
        set { withMutation(keyPath: \.previewURL) { _previewURL = newValue } }
    }
    private var _previewURL: URL?
    var previewReload: Int {
        get { access(keyPath: \.previewReload); return _previewReload }
        set { withMutation(keyPath: \.previewReload) { _previewReload = newValue } }
    }
    private var _previewReload: Int = 0
    /// A link other devices on the same Wi-Fi can open while Kyora runs.
    private(set) var shareLink: URL? {
        get { access(keyPath: \.shareLink); return _shareLink }
        set { withMutation(keyPath: \.shareLink) { _shareLink = newValue } }
    }
    private var _shareLink: URL?
    var delivery: Delivery? {
        get { access(keyPath: \.delivery); return _delivery }
        set { withMutation(keyPath: \.delivery) { _delivery = newValue } }
    }
    private var _delivery: Delivery?
    private var shells: [String: Shell] = [:]
    private var transcripts: [String: [TerminalLine]] = [:]
    let host = StudioHost()
    /// A request finished: the request, its outcome and the product's link (web products).
    var onFinished: ((WorkRequest, Outcome, URL?) -> Void)?
    private var queueTask: Task<Void, Never>?
    /// Requests that go to the coding agent even when a template would fit ("ai …", "fix", files sent with work).
    private var agentRequests: Set<String> = []

    private init() {
        store = WorkspaceStore(root: JarvisPaths.root.appendingPathComponent("Workspaces", isDirectory: true))
        if store.workspaces.isEmpty { _ = store.create(name: "Workspace 1") }
        if store.activeID == nil, let first = store.workspaces.first { store.activate(first.id) }
        host.controller = self
        refresh()
    }

    var active: Workspace? { activeID.flatMap { store.workspace($0) } }

    func refresh() {
        workspaces = store.workspaces
        activeID = store.activeID
        if let id = activeID {
            fileList = store.files(id).walk().sorted()
            lines = transcripts[id] ?? []
        } else {
            fileList = []
            lines = []
        }
    }

    // MARK: Workspaces

    @discardableResult
    func newWorkspace(_ name: String? = nil) -> Workspace {
        let n = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let ws = store.create(name: (n?.isEmpty ?? true) ? "Workspace \(store.workspaces.count + 1)" : n!)
        store.activate(ws.id)
        refresh()
        return ws
    }

    func select(_ id: String) {
        store.activate(id)
        previewURL = nil
        shareLink = nil
        refresh()
    }

    func rename(_ id: String, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        store.rename(id, to: clean)
        refresh()
    }

    func delete(_ id: String) {
        store.delete(id)
        shells[id] = nil
        transcripts[id] = nil
        if store.workspaces.isEmpty { _ = store.create(name: "Workspace 1") }
        if store.activeID == nil, let first = store.workspaces.first { store.activate(first.id) }
        refresh()
    }

    func shell(for id: String) -> Shell {
        if let s = shells[id] { return s }
        let s = Shell(fs: store.files(id), store: store, workspaceID: id, host: host)
        shells[id] = s
        return s
    }

    // MARK: Terminal

    func log(_ text: String, _ kind: TerminalLine.Kind = .info) {
        guard let id = activeID else { return }
        var t = transcripts[id] ?? []
        t.append(TerminalLine(text: text, kind: kind))
        if t.count > 600 { t.removeFirst(t.count - 600) }
        transcripts[id] = t
        lines = t
    }

    /// Run a command line in the active workspace's shell.
    func run(_ line: String) async {
        let clean = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let id = activeID else { return }
        log("$ " + clean, .input)
        busy = true
        let out = await shell(for: id).run(clean)
        busy = false
        let text = out.combined.trimmingCharacters(in: .newlines)
        if !text.isEmpty { log(text, out.status == 0 ? .output : .error) }
        refresh()
    }

    // MARK: Requests

    /// Stack a build or adjustment request on the active workspace and work through the queue.
    @discardableResult
    func request(_ text: String, korean: Bool, forceAgent: Bool = false) -> String {
        guard let id = activeID else { return "" }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return "" }
        if let r = store.enqueue(clean, in: id, korean: korean), forceAgent { agentRequests.insert(r.id) }
        log("▶ " + clean, .input)
        refresh()
        processQueue()
        return id
    }

    func processQueue() {
        guard queueTask == nil else { return }
        queueTask = Task { [weak self] in
            while let self, let id = self.activeID, var next = self.store.nextQueued(in: id) {
                next.status = .running
                next.started = Date()
                next.attempts += 1
                self.store.update(next, in: id)
                self.busy = true
                let outcome = await self.carryOut(next, in: id)
                next.status = outcome.ok ? .done : .failed
                next.summary = outcome.summary
                next.checks = outcome.checks
                next.version = outcome.version
                next.finished = Date()
                self.store.update(next, in: id)
                self.log((outcome.ok ? "✓ " : "✗ ") + outcome.summary, outcome.ok ? .output : .error)
                self.busy = false
                self.refresh()
                self.onFinished?(next, outcome, self.previewURL == nil ? nil : self.shareLink)
            }
            self?.queueTask = nil
        }
    }

    struct Outcome {
        var ok: Bool
        var summary: String
        var checks: [String] = []
        var version: Int?
    }

    /// Build a new product from the request, or apply it to the product already here: tested
    /// templates first, the coding agent for everything else (and for code Kyora did not make).
    private func carryOut(_ r: WorkRequest, in id: String) async -> Outcome {
        let fs = store.files(id)
        let existing = store.workspace(id)?.product
        let forced = agentRequests.remove(r.id) != nil
        var brief = ProgramBrief.parse(r.text)
        let old: ProgramBrief? = existing?.brief.flatMap { try? JSONDecoder().decode(ProgramBrief.self, from: Data($0.utf8)) }
        if let old, brief.template == nil || brief.template == old.template {
            // An adjustment of what is already here ("make the snake faster", "add a timer").
            brief = old.refined(by: brief, editText: r.text)
        }
        // Imported, attached or agent-written code is changed by the agent, not replaced by a template.
        let foreign = existing != nil && old == nil && !fs.walk().isEmpty
        let build = ProgramLibrary.build(brief)
        if forced || foreign || build == nil, CodeAgent.isAvailable {
            return await agentWork(r, in: id, existing: existing, brief: brief)
        }
        guard let build else {
            let what: String = brief.template ?? brief.kind
            let msg = r.korean
                ? "아직 '\(what)'(을)를 만드는 검증된 템플릿이 없고, 코딩 에이전트에는 Apple Intelligence가 필요합니다 (설정 › Apple Intelligence 및 Siri). 그동안 터미널에서 파일을 직접 편집할 수 있습니다."
                : "I have no tested template for '\(what)' yet, and the coding agent needs Apple Intelligence (Settings › Apple Intelligence & Siri). Meanwhile the files can be edited in the terminal."
            return Outcome(ok: false, summary: msg)
        }
        do {
            for (path, content) in build.files { try fs.writeText(path, content) }
            let product = ProductInfo(kind: build.kind, title: build.title, entry: build.entry, template: build.template,
                                      brief: String(data: (try? JSONEncoder().encode(brief)) ?? Data(), encoding: .utf8),
                                      stack: "html", origin: existing?.origin ?? "generated")
            store.setProduct(product, in: id)
            let version = try store.snapshot(id, summary: r.text, requestID: r.id)
            refresh()
            let checks = await host.verify(entryURL: fs.root.appendingPathComponent(String(build.entry.dropFirst())))
            await showPreview(of: id)
            let failed = checks.filter { $0.hasPrefix("✗") }
            let made = r.korean ? "\(build.title) 완성 (버전 \(version.number))" : "\(build.title) is ready (version \(version.number))"
            let missing = build.unhandled.isEmpty ? "" : (r.korean ? " · 아직 없는 것: " : " · not included yet: ") + build.unhandled.joined(separator: ", ")
            return Outcome(ok: failed.isEmpty, summary: made + missing, checks: checks, version: version.number)
        } catch {
            return Outcome(ok: false, summary: "\(error)")
        }
    }

    /// The coding agent writes or changes the files, runs the product and repairs what fails.
    private func agentWork(_ r: WorkRequest, in id: String, existing: ProductInfo?, brief: ProgramBrief) async -> Outcome {
        let fs = store.files(id)
        log(r.korean ? "코딩 에이전트가 작업합니다 (Apple Intelligence, 기기 안)…" : "The coding agent is at work (Apple Intelligence, on device)…")
        let result = await CodeAgent.run(r.text, korean: r.korean, fs: fs, entry: existing?.entry, host: host) { [weak self] line in
            self?.log(line)
        }
        guard result.rounds > 0 else { return Outcome(ok: false, summary: result.summary) }
        let files = fs.walk()
        let fallbackTitle: String = r.korean ? "새 프로그램" : "New program"
        var product = existing ?? ProductInfo(kind: brief.kind, title: brief.title ?? fallbackTitle, origin: "agent")
        let entryMissing: Bool = product.entry.map { !fs.exists($0) } ?? true
        if entryMissing {
            if fs.exists("/index.html") {
                product.entry = "/index.html"
            } else if let page = files.first(where: { $0.lowercased().hasSuffix(".html") }) {
                product.entry = page
            } else {
                product.entry = files.first
            }
        }
        product.brief = nil
        product.template = nil
        store.setProduct(product, in: id)
        let version = try? store.snapshot(id, summary: r.text, requestID: r.id)
        refresh()
        await showPreview(of: id)
        var tail = ""
        if let v = version?.number {
            let rounds: Int = result.rounds
            let plural: String = rounds == 1 ? "" : "s"
            tail = r.korean ? " (버전 \(v), \(rounds)회 시도)" : " (version \(v), \(rounds) round\(plural))"
        }
        return Outcome(ok: result.ok, summary: result.summary + tail, checks: result.checks, version: version?.number)
    }

    /// A path as one shell word.
    static func quote(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    // MARK: Preview, links and files

    func showPreview(of id: String? = nil) async {
        guard let wid = id ?? activeID, let ws = store.workspace(wid) else { return }
        let fs = store.files(wid)
        let entry = ws.product?.entry ?? "/index.html"
        guard fs.exists(entry), entry.lowercased().hasSuffix(".html") || entry.lowercased().hasSuffix(".htm") else { return }
        previewURL = fs.root.appendingPathComponent(String(entry.dropFirst()))
        previewReload += 1
        if let link = await host.link(for: fs.root) {
            shareLink = link.appendingPathComponent(String(entry.dropFirst()))
        }
    }

    /// Package the active product as a file (zip, exe, app, sh or single html) and offer it.
    func deliver(as format: String) async {
        guard let id = activeID else { return }
        let title: String = active?.product?.title ?? active?.name ?? "product"
        let safe = Packager.sanitizedName(title.replacingOccurrences(of: " ", with: "-"))
        let ext: String = format == "app" ? "app.zip" : format
        let out = "/dist/\(safe).\(ext)"
        await run("pack \(format) / -o \(Self.quote(out))")
        let fs = store.files(id)
        guard fs.exists(out), let url = try? fs.url(out) else { return }
        delivery = Delivery(url: url, title: (out as NSString).lastPathComponent)
    }

    /// Files sent to Kyora with a request for work: copied into the active workspace, then
    /// patched (ROM + IPS/BPS/UPS), converted ("to json", "into an exe"), inspected, or the
    /// request is queued for the workspace's product. Returns what Kyora says.
    func importAttachments(_ urls: [URL], request instruction: String, korean: Bool) async -> String {
        guard let id = activeID else { return "" }
        var imported: [String] = []
        for url in urls {
            guard let data = try? Data(contentsOf: url),
                  let paths = try? store.importFile(named: url.lastPathComponent, data: [UInt8](data), into: id, unpack: false) else { continue }
            imported += paths
        }
        refresh()
        guard let first = imported.first else {
            return korean ? "파일을 작업 공간에 넣지 못했습니다." : "I couldn't bring the files into the workspace, sir."
        }
        for p in imported { log("imported \(p)", .output) }
        let names = imported.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
        if store.workspace(id)?.product == nil {
            store.setProduct(ProductInfo(kind: "file", title: ((first as NSString).lastPathComponent as NSString).deletingPathExtension,
                                         entry: first, origin: "attached: \(names)"), in: id)
        }
        func ext(_ p: String) -> String { (p as NSString).pathExtension.lowercased() }
        // A ROM and its patch: apply it.
        if let patch = imported.first(where: { ["ips", "bps", "ups"].contains(ext($0)) }), let rom = imported.first(where: { $0 != patch }) {
            let out = (rom as NSString).deletingPathExtension + "-patched." + ext(rom)
            await run("\(ext(patch)) apply \(Self.quote(patch)) \(Self.quote(rom)) \(Self.quote(out))")
            if deliverFile(out) {
                return korean ? "패치를 적용했습니다: \((out as NSString).lastPathComponent). 스튜디오에서 저장하거나 보낼 수 있습니다."
                              : "Patched, sir: \((out as NSString).lastPathComponent). You can save or send it from the studio."
            }
            return korean ? "패치를 적용하지 못했습니다. 터미널에 이유가 있습니다." : "The patch didn't apply, sir. The terminal shows why."
        }
        // "convert this to json", "turn it into an exe", "json으로 바꿔줘".
        if let format = AttachmentRouting.targetFormat(in: instruction) {
            let before = Set(store.files(id).walk())
            await run("convert \(Self.quote(first)) --to \(format)")
            let made = store.files(id).walk().filter { !before.contains($0) }.sorted()
            if let out = made.first, deliverFile(out) {
                if out.lowercased().hasSuffix(".html") { await showPreview(of: id) }
                return korean ? "변환했습니다: \((out as NSString).lastPathComponent). 스튜디오에서 저장하거나 보낼 수 있습니다."
                              : "Converted, sir: \((out as NSString).lastPathComponent). You can save or send it from the studio."
            }
            return korean ? "\(format) 형식으로 변환하지 못했습니다. 터미널에 이유가 있습니다." : "I couldn't convert it to \(format), sir. The terminal shows why."
        }
        if instruction.trimmingCharacters(in: .whitespaces).isEmpty {
            for p in imported { await run("inspect \(Self.quote(p))") }
            return korean ? "\(names)을(를) 스튜디오에 넣고 분석했습니다. 자세한 내용은 터미널에 있습니다."
                          : "I've put \(names) into the studio and inspected it, sir. The details are in the terminal."
        }
        request(instruction + (korean ? " (첨부 파일: \(names))" : " (attached: \(names))"), korean: korean, forceAgent: true)
        return korean ? "\(names)을(를) 스튜디오에 넣고 요청을 대기열에 추가했습니다." : "I've put \(names) into the studio and queued your request, sir."
    }

    /// Offer a workspace file to save or send. False when it does not exist.
    @discardableResult
    private func deliverFile(_ path: String) -> Bool {
        guard let id = activeID, store.files(id).exists(path), let url = try? store.files(id).url(path) else { return false }
        delivery = Delivery(url: url, title: (path as NSString).lastPathComponent)
        Log.agent.info("Studio: delivered \((path as NSString).lastPathComponent, privacy: .public)")
        return true
    }

    /// Bring a file the user picked into the active workspace (archives are unpacked too).
    func importFile(_ url: URL) async {
        guard let id = activeID else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            log("could not read \(url.lastPathComponent)", .error)
            return
        }
        do {
            let name = url.lastPathComponent
            let paths = try store.importFile(named: name, data: [UInt8](data), into: id, unpack: false)
            log("imported \(name) (\(data.count) bytes)", .output)
            if store.workspace(id)?.product == nil {
                store.setProduct(ProductInfo(kind: "file", title: (name as NSString).deletingPathExtension, entry: paths.first, origin: "imported: \(name)"), in: id)
            }
            refresh()
            if let p = paths.first { await run("inspect \(Self.quote(p))") }
        } catch {
            log("\(error)", .error)
        }
    }

    // MARK: Observation (written out instead of the @Observable macro, which made the
    // compiler expand every property: too slow for Swift Playground on the iPad)
    private let _observationRegistrar = ObservationRegistrar()
    nonisolated func access<Member>(keyPath: KeyPath<StudioController, Member>) {
        _observationRegistrar.access(self, keyPath: keyPath)
    }
    nonisolated func withMutation<Member, MutationResult>(keyPath: KeyPath<StudioController, Member>, _ mutation: () throws -> MutationResult) rethrows -> MutationResult {
        try _observationRegistrar.withMutation(of: self, keyPath: keyPath, mutation)
    }
}

extension StudioController: Observation.Observable {}
