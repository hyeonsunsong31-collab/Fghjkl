import Foundation
import XCTest
@testable import JarvisCore

/// The coding benchmark must be honest: every hidden test is proven right by a reference
/// solution, wrong code always fails, the model never sees the hidden tests, and runaway code
/// cannot hang the device.
final class CodingBenchTests: XCTestCase {
    /// Runs a JavaScript expression with node (the app uses JavaScriptCore); nil if node is missing.
    private func node(_ program: String) throws -> String? {
        let dir: URL = FileManager.default.temporaryDirectory.appendingPathComponent("bench-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file: URL = dir.appendingPathComponent("p.js")
        try ("console.log(" + program + ");").write(to: file, atomically: true, encoding: .utf8)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["node", file.path]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()
        do { try p.run() } catch { return nil }
        let data: Data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        if p.terminationStatus == 127 { return nil }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func requireNode() throws {
        guard let out = try node("1+1"), out == "2" else { throw XCTSkip("node is not installed") }
    }

    private func evaluate(_ program: String) -> String? { (try? node(program)) ?? nil }

    func testTasksAreWellFormed() throws {
        let tasks: [BenchTask] = CodingBench.tasks
        XCTAssertEqual(tasks.count, 24)
        XCTAssertEqual(Set(tasks.map { $0.id }).count, tasks.count)
        for tier in BenchTask.Tier.allCases { XCTAssertEqual(tasks.filter { $0.tier == tier }.count, 8, tier.rawValue) }
        for t in tasks {
            XCTAssertFalse(t.examples.isEmpty, t.id)
            XCTAssertGreaterThanOrEqual(t.tests.count, 5, t.id)
            XCTAssertTrue(t.signature.contains(t.function), t.id)
            XCTAssertTrue(Set(t.examples.map { $0.args }).isDisjoint(with: Set(t.tests.map { $0.args })), "\(t.id): a hidden test is shown")
            for c in t.examples + t.tests {
                let args = try JSONSerialization.jsonObject(with: Data(c.args.utf8), options: [.fragmentsAllowed])
                XCTAssertTrue(args is [Any], "\(t.id): \(c.args)")
                XCTAssertNoThrow(try JSONSerialization.jsonObject(with: Data(c.expected.utf8), options: [.fragmentsAllowed]), "\(t.id): \(c.expected)")
            }
            XCTAssertNotNil(BenchReference.solutions[t.id], "\(t.id) has no reference solution")
        }
    }

    func testReferenceSolutionsPassEveryTest() throws {
        try requireNode()
        for t in CodingBench.tasks {
            let ref: String = try XCTUnwrap(BenchReference.solutions[t.id])
            let hidden = CodingBench.score(code: ref, task: t, evaluate: evaluate)
            XCTAssertTrue(hidden.allPassed, "\(t.id): \(hidden.failure ?? "?")")
            XCTAssertTrue(CodingBench.check(code: ref, task: t, evaluate: evaluate).allPassed, t.id)
        }
    }

    func testWrongCodeFails() throws {
        try requireNode()
        for t in CodingBench.tasks {
            let wrong: String = "function \(t.function)() { return null; }"
            XCTAssertFalse(CodingBench.score(code: wrong, task: t, evaluate: evaluate).allPassed, t.id)
            let missing = CodingBench.score(code: "function somethingElse() { return 1; }", task: t, evaluate: evaluate)
            XCTAssertFalse(missing.allPassed, t.id)
            XCTAssertTrue(missing.failure?.contains("no function named") ?? false, t.id)
        }
        let roman: BenchTask = try XCTUnwrap(CodingBench.tasks.first { $0.id == "roman" })
        // Right on the examples only (III, LVIII) but wrong on subtractive forms.
        let additive: String = "function romanToInt(s){const v={I:1,V:5,X:10,L:50,C:100,D:500,M:1000};let t=0;for(const c of s)t+=v[c];return t;}"
        XCTAssertTrue(CodingBench.check(code: additive, task: roman, evaluate: evaluate).allPassed)
        let report = CodingBench.score(code: additive, task: roman, evaluate: evaluate)
        XCTAssertFalse(report.allPassed)
        XCTAssertGreaterThan(report.passed.filter { $0 }.count, 0)
    }

    func testBannedCodeFails() throws {
        let calc: BenchTask = try XCTUnwrap(CodingBench.tasks.first { $0.id == "calculator" })
        let cheat: String = "function calculate(expr) { return eval(expr); }"
        let report = CodingBench.score(code: cheat, task: calc) { _ in XCTFail("banned code must not run"); return nil }
        XCTAssertFalse(report.allPassed)
        XCTAssertTrue(report.failure?.contains("forbids") ?? false)
    }

    func testEndlessLoopsStop() throws {
        try requireNode()
        let t: BenchTask = CodingBench.tasks[0]
        for body in ["let s = 0; while (true) { s++; } return s;", "for (;;) {} return 0;", "let i = 0; do { i = 0; } while (i < 1); return i;",
                     "let k = 0; for (let i = 0; i < 10; i += 0) k++; return k;"] {
            let code: String = "function \(t.function)(n) { \(body) }"
            let report = CodingBench.score(code: code, task: t, evaluate: evaluate)
            XCTAssertFalse(report.allPassed, body)
            XCTAssertTrue(report.failure?.contains("loop limit") ?? false, "\(body): \(report.failure ?? "nil")")
        }
    }

    func testLoopGuardLeavesStringsAndForOfAlone() {
        XCTAssertEqual(CodingBench.guardLoops("var s = 'while (x)'; // for (;;)\nfor (const a of b) {}"),
                       "var s = 'while (x)'; // for (;;)\nfor (const a of b) {}")
        XCTAssertEqual(CodingBench.guardLoops("while (i < n) i++;"), "while (__g() && (i < n)) i++;")
        XCTAssertEqual(CodingBench.guardLoops("for (let i = 0; i < n; i++) {}"), "for (let i = 0; __g() && ( i < n);  i++) {}")
        XCTAssertEqual(CodingBench.guardLoops("for(;;){}"), "for(; __g(); ){}")
        XCTAssertEqual(CodingBench.guardLoops("a.forEach(x => x); obj.while = 1;"), "a.forEach(x => x); obj.while = 1;")
    }

    func testScorerSelfCheck() throws {
        try requireNode()
        XCTAssertTrue(CodingBench.scorerWorks(evaluate: evaluate))
        // A broken engine (no result) must not pass the check.
        XCTAssertFalse(CodingBench.scorerWorks { _ in nil })
    }

    func testExtractCode() {
        XCTAssertEqual(CodingBench.extractCode("Here:\n```javascript\nfunction f(){return 1;}\n```\nDone."), "function f(){return 1;}")
        XCTAssertEqual(CodingBench.extractCode("```\nfunction g(){}\n```"), "function g(){}")
        XCTAssertEqual(CodingBench.extractCode("function h(){ return 2; }"), "function h(){ return 2; }")
    }

    /// A scripted "model": wrong first, right after seeing a failing example. The hidden tests
    /// never appear in anything the model is sent.
    func testRepairUsesExamplesOnlyAndNeverLeaksHiddenTests() async throws {
        try requireNode()
        let task: BenchTask = try XCTUnwrap(CodingBench.tasks.first { $0.id == "run-length" })
        var prompts: [String] = []
        let wrong: String = "```javascript\nfunction rle(s){ return s; }\n```"
        let right: String = "```javascript\n" + (BenchReference.solutions["run-length"] ?? "") + "\n```"
        var temperatures: [Double] = []
        let result = await CodingBench.solve(task, ask: { (p: String, temperature: Double) async -> String? in
            prompts.append(p)
            temperatures.append(temperature)
            return prompts.count == 1 ? wrong : right
        }, evaluate: evaluate)
        XCTAssertTrue(result.passed)
        XCTAssertFalse(result.firstTry)
        XCTAssertEqual(result.answers, 2)
        XCTAssertEqual(result.testsPassed, task.tests.count)
        XCTAssertTrue(prompts[1].contains("Your previous answer was"))
        XCTAssertEqual(temperatures, [0.2, 0.35])
        for p in prompts {
            for hidden in task.tests { XCTAssertFalse(p.contains(hidden.args), "hidden test \(hidden.args) leaked") }
        }
    }

    /// Always wrong: six answers, one of them a fresh start, never a hidden test in a prompt.
    func testSixAnswersWithAFreshStart() async throws {
        try requireNode()
        let task: BenchTask = try XCTUnwrap(CodingBench.tasks.first { $0.id == "roman" })
        var prompts: [String] = []
        let result = await CodingBench.solve(task, ask: { (p: String, _: Double) async -> String? in
            prompts.append(p)
            return "```javascript\nfunction romanToInt(s){ return 0; }\n```"
        }, evaluate: evaluate)
        XCTAssertFalse(result.passed)
        XCTAssertEqual(result.answers, 6)
        XCTAssertEqual(prompts.count, 6)
        XCTAssertTrue(prompts[3].contains("from scratch"))
        XCTAssertFalse(prompts[3].contains("Your previous answer was"))
        for p in prompts { for hidden in task.tests { XCTAssertFalse(p.contains(hidden.args)) } }
    }

    func testRunSummary() {
        let r = CodingBench.Run(version: CodingBench.version, engine: "test", date: Date(), results: [
            .init(id: "a", tier: .easy, passed: true, firstTry: true, testsPassed: 5, testsTotal: 5, answers: 1, seconds: 1, note: ""),
            .init(id: "b", tier: .hard, passed: false, firstTry: false, testsPassed: 2, testsTotal: 6, answers: 3, seconds: 2, note: "x")
        ])
        XCTAssertEqual(r.passed, 1)
        XCTAssertEqual(r.rate, 0.5, accuracy: 1e-9)
        XCTAssertEqual(r.tier(.hard).total, 1)
        XCTAssertFalse(r.complete)
    }
}
