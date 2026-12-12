import KyoraCore
import Foundation
import FoundationModels
import os

/// The studio's coding agent (Apple Intelligence, on device). Each round it reads the workspace,
/// asks the model for file edits, applies them, runs the product, and feeds what failed into the
/// next round — until everything works or the rounds run out (then it says exactly what still
/// fails). Used when no tested template fits a request, and for "fix / modify this code".
@MainActor
enum CodeAgent {
    struct Outcome {
        var ok: Bool
        var summary: String
        var checks: [String]
        var rounds: Int
    }

    /// What the model proposed, in plain types.
    struct Plan: Sendable {
        var summary: String
        var edits: [CodeEdit]

        init(_ generated: GeneratedCodePlan) {
            summary = generated.summary
            edits = generated.edits.compactMap { e in
                guard let action = CodeEdit.action(from: e.action) else { return nil }
                return CodeEdit(path: e.path, action: action, search: e.search, replacement: e.replacement)
            }
        }
    }

    static var isAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    /// What the next round is told when an answer could not be used (usually: it was cut off).
    static let tooLong = "Your previous answer could not be used, probably because it was too long. Make fewer and smaller edits " +
        "this time: use patch with short search and replacement texts, and if the product is big, write the most important file " +
        "first; the other files can be added in the next round."

    static let instructions = """
    You are Kyora's on-device software engineer. Change the project files to do exactly what the user asks and make \
    sure the result really works: no placeholders, no TODO comments, no missing functions, no fake data unless asked. \
    Web products are plain HTML, CSS and JavaScript that run offline in a browser (index.html is the entry). \
    Keep files small and clear. Use "create" for a new file, "replace" to rewrite a small file completely, "patch" to \
    change part of a big file (copy the search lines exactly from the file shown), and "delete" to remove a file.
    """

    static func run(_ request: String, korean: Bool, fs: SandboxFS, entry: String?, host: StudioHost, maxRounds: Int = 6,
                    log: @escaping (String) -> Void) async -> Outcome {
        guard isAvailable else {
            let msg = korean
                ? "코딩 에이전트에는 Apple Intelligence가 필요합니다 (설정 › Apple Intelligence 및 Siri). 템플릿으로 만들 수 있는 것은 지금도 만들 수 있습니다."
                : "The coding agent needs Apple Intelligence (Settings › Apple Intelligence & Siri). Template products can still be built."
            return Outcome(ok: false, summary: msg, checks: [], rounds: 0)
        }
        var problems: [String] = []
        var budget = 4_000
        var lastSummary = ""
        var lastChecks: [String] = []
        for round in 1...maxRounds {
            let prompt = makePrompt(request, fs: fs, problems: problems, budget: budget, korean: korean)
            let session = LanguageModelSession(instructions: instructions)
            let options = GenerationOptions(temperature: 0.2, maximumResponseTokens: 1600)
            let plan: Plan
            do {
                plan = try await withDeadline(seconds: 120) {
                    let response = try await session.respond(to: prompt, generating: GeneratedCodePlan.self, options: options)
                    return Plan(response.content)
                }
            } catch let error as LanguageModelSession.GenerationError {
                if case .exceededContextWindowSize = error { budget = max(800, budget / 2) }
                problems = [tooLong]
                log("round \(round): the model could not answer (\(error))")
                continue
            } catch {
                problems = [tooLong]
                log("round \(round): \(error)")
                continue
            }
            lastSummary = plan.summary
            let applied = CodeEditApplier.apply(plan.edits, to: fs)
            log("round \(round): " + (applied.applied.isEmpty ? "no edits" : applied.applied.joined(separator: ", ")))
            for f in applied.failed { log("  ✗ " + f) }
            let checks = await verify(fs: fs, entry: entry, host: host)
            lastChecks = checks
            var failed: [String] = checks.filter { $0.hasPrefix("✗") }
            failed += applied.failed.map { "✗ " + $0 }
            if failed.isEmpty && !applied.applied.isEmpty {
                Log.agent.info("Code agent: done in \(round, privacy: .public) round(s)")
                return Outcome(ok: true, summary: plan.summary, checks: checks, rounds: round)
            }
            problems = failed.isEmpty ? ["no file was changed; make the edits the request needs"] : failed
        }
        Log.agent.error("Code agent: still failing after \(maxRounds, privacy: .public) rounds")
        let still: String = korean ? "아직 해결되지 않은 문제: " : "Still failing: "
        var summary = lastSummary.isEmpty ? "" : lastSummary + " "
        summary += still
        summary += problems.prefix(3).joined(separator: "; ")
        return Outcome(ok: false, summary: summary, checks: lastChecks, rounds: maxRounds)
    }

    /// Answer a question about the workspace's code ("explain game.js") without changing it.
    static func explain(_ question: String, fs: SandboxFS, korean: Bool) async -> (ok: Bool, text: String) {
        guard isAvailable else {
            return (false, korean ? "설명에는 Apple Intelligence가 필요합니다." : "explain: needs Apple Intelligence")
        }
        let prompt = makePrompt(question, fs: fs, problems: [], budget: 3_500, korean: korean)
            + "\n\nAnswer the request in plain sentences; do not change any file."
        let session = LanguageModelSession(instructions: "You explain code clearly and briefly to the person who owns it.")
        do {
            let text = try await withDeadline(seconds: 60) {
                try await session.respond(to: prompt, options: GenerationOptions(temperature: 0.3, maximumResponseTokens: 600)).content
            }
            return (true, text)
        } catch {
            return (false, "explain: \(error)")
        }
    }

    /// The request, the project's files (most relevant first, trimmed to `budget`) and the last problems.
    static func makePrompt(_ request: String, fs: SandboxFS, problems: [String], budget: Int, korean: Bool) -> String {
        let paths = fs.walk().filter { !$0.hasPrefix("/dist/") && !$0.hasPrefix("/.") }.sorted { rank($0) < rank($1) }
        var lines: [String] = ["Request: \(request)", "", "Files in the project:"]
        for p in paths.prefix(40) {
            let size = (try? fs.read(p).count) ?? 0
            lines.append("\(p) (\(size) bytes)")
        }
        if paths.isEmpty { lines.append("(none yet — create the product from scratch, starting with /index.html)") }
        var left = budget
        for p in paths where left > 200 {
            guard let data = try? fs.read(p), data.count < 200_000, let text = TextSniffer.decode(data) else { continue }
            let excerpt = text.count > left ? String(text.prefix(left)) + "\n… (rest of the file not shown)" : text
            lines.append("")
            lines.append("=== \(p) ===")
            lines.append(excerpt)
            left -= excerpt.count
        }
        if !problems.isEmpty {
            lines.append("")
            lines.append("Problems found when the product was run last time — fix them:")
            for p in problems.prefix(8) { lines.append(p) }
        }
        lines.append("")
        lines.append(korean ? "Write the summary in Korean." : "Write the summary in English.")
        return lines.joined(separator: "\n")
    }

    /// Entry page first, then scripts, styles, data, the rest.
    static func rank(_ path: String) -> Int {
        let lower = path.lowercased()
        if lower == "/index.html" { return 0 }
        switch (lower as NSString).pathExtension {
        case "html", "htm": return 1
        case "js", "mjs", "ts": return 2
        case "css": return 3
        case "json": return 4
        case "py", "swift", "c", "cpp", "java", "go", "rs", "rb", "php", "cs", "kt", "lua": return 5
        default: return 9
        }
    }

    /// Run what can be run: the web page (errors + its self-test) and JSON files.
    static func verify(fs: SandboxFS, entry: String?, host: StudioHost) async -> [String] {
        var checks: [String] = []
        for p in fs.walk() where p.lowercased().hasSuffix(".json") {
            if let data = try? fs.read(p), (try? JSONSerialization.jsonObject(with: Data(data))) == nil {
                checks.append("✗ \(p) is not valid JSON")
            }
        }
        var page = "/index.html"
        if let entry, entry.lowercased().hasSuffix(".html") || entry.lowercased().hasSuffix(".htm") { page = entry }
        if fs.exists(page) {
            let url = fs.root.appendingPathComponent(String(page.dropFirst()))
            checks += await host.verify(entryURL: url)
        }
        return checks
    }
}
