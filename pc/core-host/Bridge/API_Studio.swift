import Foundation

// The studio (Studio/StudioController.swift on the iPad) on the original Core: the workspace store
// (Documents › Kyora › Workspaces: slots, files, stacked requests, versions), one Kyora shell per
// workspace, the program library (briefs and tested templates), the coding agent's file edits, the
// packager's names, StudioRouting, and the coding bench's prompts and scoring. What the shell cannot do
// itself (run JavaScript, show and check web pages, serve them to the network, the coding agent,
// downloads) it asks the app for through reverse calls (host.perform, host.agent, host.fetch), as the
// iPad's StudioHost answered them. The app makes one studio call at a time.

extension HostState {
    /// The shell's host on the PC: every question goes back to the app.
    final class BridgeShellHost: ShellHost, @unchecked Sendable {
        weak var rpc: KyoraRPC?
        init(rpc: KyoraRPC) { self.rpc = rpc }

        struct PerformCall: Codable { var kind: String; var path: String; var file: String?; var args: [String]; var stdin: String; var workspace: String; var cwd: String }
        struct AgentCall: Codable { var request: String; var workspace: String }
        struct FetchCall: Codable { var url: String }
        struct OutputDTO: Codable { var stdout: String; var stderr: String; var status: Int32 }
        struct FetchDTO: Codable { var data: Blob; var mime: String? }

        func perform(_ kind: String, path: String, args: [String], shell: Shell, stdin: [UInt8]) async -> ShellOutput? {
            guard let rpc else { return nil }
            let file = try? shell.fs.url(path, cwd: shell.cwd).path
            let call = PerformCall(kind: kind, path: path, file: file, args: args, stdin: String(decoding: stdin, as: UTF8.self),
                                   workspace: shell.workspaceID, cwd: shell.cwd)
            let answer = try? await rpc.call("host.perform", call, as: OutputDTO?.self)
            guard let out = answer ?? nil else { return nil }
            return ShellOutput(stdout: Array(out.stdout.utf8), stderr: out.stderr, status: out.status)
        }

        func agent(_ request: String, shell: Shell) async -> ShellOutput? {
            guard let rpc else { return nil }
            let answer = try? await rpc.call("host.agent", AgentCall(request: request, workspace: shell.workspaceID), as: OutputDTO?.self)
            guard let out = answer ?? nil else { return nil }
            return ShellOutput(stdout: Array(out.stdout.utf8), stderr: out.stderr, status: out.status)
        }

        func fetch(_ url: URL) async throws -> (data: Data, mime: String?) {
            guard let rpc else { throw RPCError.invalid("no app to download with") }
            let r: FetchDTO = try await rpc.call("host.fetch", FetchCall(url: url.absoluteString))
            return (r.data.data, r.mime)
        }
    }

    final class StudioSlot: @unchecked Sendable {
        let store: WorkspaceStore
        var shells: [String: Shell] = [:]
        let host: BridgeShellHost
        init(store: WorkspaceStore, host: BridgeShellHost) { self.store = store; self.host = host }

        func shell(_ id: String) -> Shell {
            if let s = shells[id] { return s }
            let s = Shell(fs: store.files(id), store: store, workspaceID: id, host: host)
            shells[id] = s
            return s
        }
    }

    struct StudioOpenParams: Codable { var root: String }
    struct StudioIDParams: Codable { var id: String }
    struct StudioNameParams: Codable { var name: String? }
    struct StudioRenameParams: Codable { var id: String; var name: String }
    struct StudioStateDTO: Codable { var workspaces: [Workspace]; var activeID: String?; var files: [String]; var root: String? }
    struct StudioEnqueueParams: Codable { var id: String; var text: String; var korean: Bool }
    struct StudioUpdateParams: Codable { var id: String; var request: WorkRequest }
    struct StudioProductParams: Codable { var id: String; var product: ProductInfo? }
    struct StudioSnapshotParams: Codable { var id: String; var summary: String; var requestID: String? }
    struct StudioImportParams: Codable { var id: String; var name: String; var data: Blob; var unpack: Bool? }
    struct StudioFileParams: Codable { var id: String; var path: String }
    struct StudioWriteParams: Codable { var id: String; var path: String; var text: String }
    struct StudioRestoreParams: Codable { var id: String; var version: Int }
    struct StudioChangesParams: Codable { var id: String; var from: Int; var to: Int? }
    struct ShellRunParams: Codable { var id: String; var line: String }
    struct ShellRunResult: Codable { var stdout: String; var stderr: String; var status: Int32; var combined: String; var cwd: String }
    struct OptionalRequest: Codable { var request: WorkRequest? }
    struct OptionalText: Codable { var text: String? }
    struct PathsResult: Codable { var paths: [String] }

    struct BriefParams: Codable { var text: String }
    struct RefineBriefParams: Codable { var old: ProgramBrief; var edit: ProgramBrief; var editText: String }
    struct BuildParams: Codable { var brief: ProgramBrief }
    struct BuildDTO: Codable {
        var files: [String: String]; var entry: String; var title: String; var template: String; var kind: String
        var handled: [String]; var unhandled: [String]; var howTo: String
    }
    struct OptionalBuild: Codable { var build: BuildDTO? }
    struct EditsParams: Codable { var id: String; var edits: [EditDTO] }
    struct EditDTO: Codable { var path: String; var action: String; var search: String; var replacement: String }
    struct EditsResult: Codable { var applied: [String]; var failed: [String] }

    struct BenchCaseDTO: Codable { var args: String; var expected: String }
    struct BenchTaskDTO: Codable {
        var id: String; var tier: String; var function: String; var signature: String; var prompt: String
        var examples: [BenchCaseDTO]; var tests: [BenchCaseDTO]; var banned: [String]
    }
    struct BenchInfoDTO: Codable {
        var version: Int; var repairRounds: Int; var temperatures: [Double]; var freshStartRound: Int; var instructions: String
        var tasks: [BenchTaskDTO]; var probe: BenchTaskDTO
    }
    struct BenchPromptParams: Codable { var task: BenchTaskDTO; var previous: String?; var failure: String?; var fresh: Bool? }
    struct BenchAnswerParams: Codable { var answer: String }
    struct BenchProgramParams: Codable { var task: BenchTaskDTO; var code: String; var cases: String }
    struct BenchProgramResult: Codable { var program: String?; var broken: String?; var count: Int }
    struct BenchReportParams: Codable { var text: String?; var count: Int }
    struct BenchReportResult: Codable { var passed: [Bool]; var failure: String?; var allPassed: Bool }

    static func taskDTO(_ t: BenchTask) -> BenchTaskDTO {
        BenchTaskDTO(id: t.id, tier: t.tier.rawValue, function: t.function, signature: t.signature, prompt: t.prompt,
                     examples: t.examples.map { BenchCaseDTO(args: $0.args, expected: $0.expected) },
                     tests: t.tests.map { BenchCaseDTO(args: $0.args, expected: $0.expected) }, banned: t.banned)
    }

    static func task(_ d: BenchTaskDTO) -> BenchTask {
        BenchTask(id: d.id, tier: BenchTask.Tier(rawValue: d.tier) ?? .easy, function: d.function, signature: d.signature, prompt: d.prompt,
                  examples: d.examples.map { BenchCase(args: $0.args, expected: $0.expected) },
                  tests: d.tests.map { BenchCase(args: $0.args, expected: $0.expected) }, banned: d.banned)
    }

    /// CodingBench.scorerWorks's made-up task (not part of the benchmark).
    static let benchProbe = BenchTask(id: "scorer-check", tier: .easy, function: "add", signature: "function add(a, b)", prompt: "Add a and b.",
                                      examples: [BenchCase(args: "[1,2]", expected: "3")],
                                      tests: [BenchCase(args: "[2,3]", expected: "5"), BenchCase(args: "[-1,1]", expected: "0")])

    /// The open studio (one store per app), shared by the handlers.
    final class StudioBox: @unchecked Sendable { var slot: StudioSlot? }

    func registerStudio() {
        let host = BridgeShellHost(rpc: rpc)
        let box = StudioBox()
        @Sendable func slot() throws -> StudioSlot {
            guard let s = box.slot else { throw RPCError.invalid("the studio is not open") }
            return s
        }
        @Sendable func state(_ s: StudioSlot) -> StudioStateDTO {
            let id = s.store.activeID
            let files = id.map { s.store.files($0) }
            return StudioStateDTO(workspaces: s.store.workspaces, activeID: id, files: files?.walk().sorted() ?? [], root: files?.root.path)
        }

        // The store: StudioController.init and its workspace actions.
        rpc.on("studio.open") { (p: StudioOpenParams) -> StudioStateDTO in
            let store = WorkspaceStore(root: URL(fileURLWithPath: p.root, isDirectory: true))
            if store.workspaces.isEmpty { _ = store.create(name: "Workspace 1") }
            if store.activeID == nil, let first = store.workspaces.first { store.activate(first.id) }
            let s = StudioSlot(store: store, host: host)
            box.slot = s
            return state(s)
        }
        rpc.on("studio.state") { (_: Empty) -> StudioStateDTO in state(try slot()) }
        rpc.on("studio.create") { (p: StudioNameParams) -> StudioStateDTO in
            let s = try slot()
            let n = p.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let ws = s.store.create(name: n.isEmpty ? "Workspace \(s.store.workspaces.count + 1)" : n)
            s.store.activate(ws.id)
            return state(s)
        }
        rpc.on("studio.activate") { (p: StudioIDParams) -> StudioStateDTO in
            let s = try slot(); s.store.activate(p.id); return state(s)
        }
        rpc.on("studio.rename") { (p: StudioRenameParams) -> StudioStateDTO in
            let s = try slot()
            let clean = p.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty { s.store.rename(p.id, to: clean) }
            return state(s)
        }
        rpc.on("studio.delete") { (p: StudioIDParams) -> StudioStateDTO in
            let s = try slot()
            s.store.delete(p.id)
            s.shells[p.id] = nil
            if s.store.workspaces.isEmpty { _ = s.store.create(name: "Workspace 1") }
            if s.store.activeID == nil, let first = s.store.workspaces.first { s.store.activate(first.id) }
            return state(s)
        }

        // Requests, products and versions.
        rpc.on("studio.enqueue") { (p: StudioEnqueueParams) -> OptionalRequest in
            OptionalRequest(request: try slot().store.enqueue(p.text, in: p.id, korean: p.korean))
        }
        rpc.on("studio.nextQueued") { (p: StudioIDParams) -> OptionalRequest in
            OptionalRequest(request: try slot().store.nextQueued(in: p.id))
        }
        rpc.on("studio.update") { (p: StudioUpdateParams) -> Empty in try slot().store.update(p.request, in: p.id); return Empty() }
        rpc.on("studio.setProduct") { (p: StudioProductParams) -> Empty in try slot().store.setProduct(p.product, in: p.id); return Empty() }
        rpc.on("studio.snapshot") { (p: StudioSnapshotParams) -> WorkVersion in
            try slot().store.snapshot(p.id, summary: p.summary, requestID: p.requestID)
        }
        rpc.on("studio.restore") { (p: StudioRestoreParams) -> StudioStateDTO in
            let s = try slot(); try s.store.restore(p.id, version: p.version); return state(s)
        }
        rpc.on("studio.changes") { (p: StudioChangesParams) -> StringResult in
            StringResult(value: try slot().store.changes(p.id, from: p.from, to: p.to ?? 0))
        }
        rpc.on("studio.importFile") { (p: StudioImportParams) -> PathsResult in
            PathsResult(paths: try slot().store.importFile(named: p.name, data: p.data.bytes, into: p.id, unpack: p.unpack ?? false))
        }

        // Files of a workspace (SandboxFS).
        rpc.on("studio.read") { (p: StudioFileParams) -> OptionalText in
            let fs = try slot().store.files(p.id)
            guard let bytes = try? fs.read(p.path) else { return OptionalText(text: nil) }
            return OptionalText(text: TextSniffer.decode(bytes))
        }
        rpc.on("studio.write") { (p: StudioWriteParams) -> Empty in try slot().store.files(p.id).writeText(p.path, p.text); return Empty() }
        rpc.on("studio.exists") { (p: StudioFileParams) -> BoolResult in BoolResult(value: try slot().store.files(p.id).exists(p.path)) }
        rpc.on("studio.url") { (p: StudioFileParams) -> OptionalText in
            OptionalText(text: try? slot().store.files(p.id).url(p.path).path)
        }

        // The Kyora shell of a workspace (async: its host may call back into the app).
        rpc.onAsync("shell.run") { (p: ShellRunParams) -> ShellRunResult in
            let shell = try slot().shell(p.id)
            let out = await shell.run(p.line)
            return ShellRunResult(stdout: String(decoding: out.stdout, as: UTF8.self), stderr: out.stderr, status: out.status,
                                  combined: out.combined, cwd: shell.cwd)
        }

        // The program library, StudioRouting, code edits and names.
        rpc.on("program.parse", .pure) { (p: BriefParams) -> ProgramBrief in ProgramBrief.parse(p.text) }
        rpc.on("program.refine", .pure) { (p: RefineBriefParams) -> ProgramBrief in p.old.refined(by: p.edit, editText: p.editText) }
        rpc.on("program.build", .pure) { (p: BuildParams) -> OptionalBuild in
            guard let b = ProgramLibrary.build(p.brief) else { return OptionalBuild(build: nil) }
            return OptionalBuild(build: BuildDTO(files: b.files, entry: b.entry, title: b.title, template: b.template, kind: b.kind,
                                                 handled: b.handled, unhandled: b.unhandled, howTo: b.howTo))
        }
        rpc.on("program.isStudioWork", .pure) { (p: BriefParams) -> BoolResult in
            BoolResult(value: StudioRouting.isStudioWork(p.text, parsed: CommandGrammar().parse(p.text)))
        }
        rpc.on("program.sanitizedName", .pure) { (p: BriefParams) -> StringResult in StringResult(value: Packager.sanitizedName(p.text)) }
        rpc.on("edits.apply") { (p: EditsParams) -> EditsResult in
            let fs = try slot().store.files(p.id)
            let edits = p.edits.compactMap { e -> CodeEdit? in
                guard let action = CodeEdit.action(from: e.action) else { return nil }
                return CodeEdit(path: e.path, action: action, search: e.search, replacement: e.replacement)
            }
            let r = CodeEditApplier.apply(edits, to: fs)
            return EditsResult(applied: r.applied, failed: r.failed)
        }

        // The coding bench: its tasks and rules, prompts, answers, programs and reports. The app runs the
        // programs (its JavaScript engine) and asks its language model.
        rpc.on("bench.info", .pure) { (_: Empty) -> BenchInfoDTO in
            BenchInfoDTO(version: CodingBench.version, repairRounds: CodingBench.repairRounds, temperatures: CodingBench.temperatures,
                         freshStartRound: CodingBench.freshStartRound, instructions: CodingBench.instructions,
                         tasks: CodingBench.tasks.map(Self.taskDTO), probe: Self.taskDTO(Self.benchProbe))
        }
        rpc.on("bench.prompt", .pure) { (p: BenchPromptParams) -> StringResult in
            StringResult(value: CodingBench.prompt(for: Self.task(p.task), previous: p.previous, failure: p.failure, freshStart: p.fresh ?? false))
        }
        rpc.on("bench.extract", .pure) { (p: BenchAnswerParams) -> StringResult in StringResult(value: CodingBench.extractCode(p.answer)) }
        rpc.on("bench.program", .pure) { (p: BenchProgramParams) -> BenchProgramResult in
            let task = Self.task(p.task)
            let cases = p.cases == "examples" ? task.examples : task.tests
            if let broken = CodingBench.ruleBroken(p.code, task: task) { return BenchProgramResult(program: nil, broken: broken, count: cases.count) }
            return BenchProgramResult(program: CodingBench.program(code: p.code, task: task, cases: cases), broken: nil, count: cases.count)
        }
        rpc.on("bench.report", .pure) { (p: BenchReportParams) -> BenchReportResult in
            let r = CodingBench.parseReport(p.text, count: p.count)
            return BenchReportResult(passed: r.passed, failure: r.failure, allPassed: r.allPassed)
        }
    }
}
