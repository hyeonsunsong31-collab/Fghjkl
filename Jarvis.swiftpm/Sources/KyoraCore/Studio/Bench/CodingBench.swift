import Foundation

/// One input and its expected output, both as JSON text (`args` is a JSON array of arguments).
public struct BenchCase: Equatable, Sendable {
    public var args: String
    public var expected: String

    public init(args: String, expected: String) {
        self.args = args
        self.expected = expected
    }
}

/// One function-writing task of the coding benchmark. The model sees only `prompt`,
/// `signature` and the public `examples`; the hidden `tests` decide the score and are never
/// shown to it (not even in repair rounds, which quote failing *examples* only).
public struct BenchTask: Equatable, Sendable {
    public enum Tier: String, Codable, Sendable, CaseIterable {
        case easy, medium, hard
    }

    public var id: String
    public var tier: Tier
    public var function: String
    public var signature: String
    public var prompt: String
    public var examples: [BenchCase]
    public var tests: [BenchCase]
    /// Text the solution must not contain (e.g. `eval` in the calculator task).
    public var banned: [String] = []

    public init(id: String, tier: Tier, function: String, signature: String, prompt: String, examples: [BenchCase], tests: [BenchCase], banned: [String] = []) {
        self.id = id
        self.tier = tier
        self.function = function
        self.signature = signature
        self.prompt = prompt
        self.examples = examples
        self.tests = tests
        self.banned = banned
    }
}

/// Kyora's vibe-coding stats: a fixed set of JavaScript tasks scored on the device with hidden
/// tests. Nothing here is estimated or copied from elsewhere: a score exists only after the
/// on-device model has written the code and the hidden tests have run it.
public enum CodingBench {
    /// Bump when the tasks change, so results of different task sets are never compared.
    public static let version: Int = 1
    /// Repair rounds after the first answer (using failing public examples only): six answers
    /// in all, the same budget as the studio's coding agent (`CodeAgent.run`, six rounds).
    public static let repairRounds: Int = 5
    /// Sampling temperature per answer: careful first, then more varied so a repeated mistake
    /// is not simply written again.
    public static let temperatures: [Double] = [0.2, 0.35, 0.5, 0.7, 0.5, 0.35]
    /// The answer that starts over from scratch instead of patching the previous code.
    public static let freshStartRound: Int = 3
    /// Loop iterations allowed per test case before the run counts as hung.
    public static let loopLimit: Int = 3_000_000

    public static let instructions: String = """
    You are an expert JavaScript programmer. Write correct, complete, efficient plain JavaScript (ES2020) \
    with no imports and no console output. Handle edge cases such as empty input. Answer with only the \
    complete function in one ```javascript code block.
    """

    // MARK: Prompts

    /// What the model is asked: the task, the signature and the public examples. A repair round
    /// adds the previous code and the example it failed.
    public static func prompt(for task: BenchTask, previous: String? = nil, failure: String? = nil, freshStart: Bool = false) -> String {
        var lines: [String] = []
        lines.append("Write this JavaScript function.")
        lines.append("Task: " + task.prompt)
        lines.append("Signature: " + task.signature)
        lines.append("Examples:")
        for ex in task.examples {
            lines.append("  " + task.function + "(" + argumentList(ex.args) + ") returns " + ex.expected)
        }
        if !task.banned.isEmpty {
            lines.append("Do not use: " + task.banned.joined(separator: ", ") + ".")
        }
        if freshStart, let failure {
            lines.append("")
            lines.append("Earlier attempts were wrong (" + failure + "). Think again about the task and the examples, then write a new solution from scratch.")
        } else if let previous, let failure {
            lines.append("")
            lines.append("Your previous answer was:")
            lines.append("```javascript\n" + previous + "\n```")
            lines.append("It is wrong: " + failure + ". Find the mistake and answer with the corrected complete function.")
        }
        return lines.joined(separator: "\n")
    }

    /// "[1, [2, 3]]" → "1, [2, 3]".
    public static func argumentList(_ json: String) -> String {
        let t: String = json.trimmingCharacters(in: .whitespaces)
        guard t.hasPrefix("["), t.hasSuffix("]") else { return t }
        return String(t.dropFirst().dropLast())
    }

    // MARK: Reading the answer

    /// The JavaScript in a model answer: the first fenced block, else the text itself.
    public static func extractCode(_ answer: String) -> String {
        if let open = answer.range(of: "```") {
            var rest: Substring = answer[open.upperBound...]
            // Skip the language tag on the fence line.
            if let newline = rest.firstIndex(of: "\n") {
                let tag: String = rest[rest.startIndex..<newline].trimmingCharacters(in: .whitespaces)
                if tag.count < 15 && !tag.contains("(") { rest = rest[rest.index(after: newline)...] }
            }
            if let close = rest.range(of: "```") { return String(rest[rest.startIndex..<close.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines) }
            return String(rest).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return answer.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A rule the code breaks (banned text), or nil.
    public static func ruleBroken(_ code: String, task: BenchTask) -> String? {
        for word in task.banned where code.contains(word) { return "uses \(word), which the task forbids" }
        return nil
    }

    // MARK: Loop guard

    /// Puts a counter into every `while` and classic `for` condition (`__g() && (cond)`), so a
    /// runaway loop throws "loop limit" instead of hanging the device. Strings, template
    /// literals and comments are left alone; `for…of` / `for…in` loops are finite and unchanged.
    public static func guardLoops(_ code: String) -> String {
        let c: [Character] = Array(code)
        var out: String = ""
        var i: Int = 0
        while i < c.count {
            let ch: Character = c[i]
            if let end = skipNonCode(c, i) {
                out += String(c[i..<end])
                i = end
                continue
            }
            if isIdentifierStart(ch) && (i == 0 || !isIdentifierPart(c[i - 1]) && c[i - 1] != ".") {
                var j: Int = i
                while j < c.count && isIdentifierPart(c[j]) { j += 1 }
                let word: String = String(c[i..<j])
                out += word
                i = j
                guard word == "while" || word == "for" else { continue }
                var k: Int = i
                while k < c.count && c[k].isWhitespace { k += 1 }
                guard k < c.count, c[k] == "(", let close = matchingParen(c, k) else { continue }
                let inner: String = String(c[(k + 1)..<close])
                out += String(c[i...k])  // whitespace and "("
                if word == "while" {
                    out += "__g() && (" + guardLoops(inner) + ")"
                } else {
                    let parts: [String] = splitTopLevelSemicolons(inner)
                    if parts.count == 3 {
                        let cond: String = parts[1].trimmingCharacters(in: .whitespaces)
                        let guarded: String = cond.isEmpty ? "__g()" : "__g() && (" + guardLoops(parts[1]) + ")"
                        out += guardLoops(parts[0]) + "; " + guarded + "; " + guardLoops(parts[2])
                    } else {
                        out += guardLoops(inner)
                    }
                }
                out += ")"
                i = close + 1
                continue
            }
            out.append(ch)
            i += 1
        }
        return out
    }

    private static func isIdentifierStart(_ ch: Character) -> Bool { ch.isLetter || ch == "_" || ch == "$" }
    private static func isIdentifierPart(_ ch: Character) -> Bool { ch.isLetter || ch.isNumber || ch == "_" || ch == "$" }

    /// If a string, template literal or comment starts at `i`, the index just after it.
    private static func skipNonCode(_ c: [Character], _ i: Int) -> Int? {
        let ch: Character = c[i]
        if ch == "/" && i + 1 < c.count {
            if c[i + 1] == "/" {
                var j: Int = i + 2
                while j < c.count && c[j] != "\n" { j += 1 }
                return j
            }
            if c[i + 1] == "*" {
                var j: Int = i + 2
                while j + 1 < c.count && !(c[j] == "*" && c[j + 1] == "/") { j += 1 }
                return Swift.min(j + 2, c.count)
            }
        }
        if ch == "\"" || ch == "'" || ch == "`" {
            var j: Int = i + 1
            while j < c.count && c[j] != ch {
                if c[j] == "\\" { j += 1 }
                j += 1
            }
            return Swift.min(j + 1, c.count)
        }
        return nil
    }

    /// Index of the ")" matching the "(" at `open`.
    private static func matchingParen(_ c: [Character], _ open: Int) -> Int? {
        var depth: Int = 0
        var i: Int = open
        while i < c.count {
            if let end = skipNonCode(c, i) { i = end; continue }
            if c[i] == "(" { depth += 1 }
            if c[i] == ")" {
                depth -= 1
                if depth == 0 { return i }
            }
            i += 1
        }
        return nil
    }

    /// "a; b; c" split at semicolons outside brackets and strings.
    private static func splitTopLevelSemicolons(_ s: String) -> [String] {
        let c: [Character] = Array(s)
        var parts: [String] = []
        var start: Int = 0
        var depth: Int = 0
        var i: Int = 0
        while i < c.count {
            if let end = skipNonCode(c, i) { i = end; continue }
            let ch: Character = c[i]
            if ch == "(" || ch == "[" || ch == "{" { depth += 1 }
            if ch == ")" || ch == "]" || ch == "}" { depth -= 1 }
            if ch == ";" && depth == 0 {
                parts.append(String(c[start..<i]))
                start = i + 1
            }
            i += 1
        }
        parts.append(String(c[start..<c.count]))
        return parts
    }

    // MARK: The test program

    /// A self-contained JavaScript program: defines the candidate, runs it on `cases` with a
    /// deep comparison (numbers to 1e-9) and evaluates to a JSON report string.
    public static func program(code: String, task: BenchTask, cases: [BenchCase]) -> String {
        var list: String = "["
        for (i, c) in cases.enumerated() {
            if i > 0 { list += "," }
            list += "[" + c.args + "," + c.expected + "]"
        }
        list += "]"
        // Placeholders instead of string interpolation: a long interpolated literal took
        // seconds to type-check.
        var p: String = programTemplate
        p = p.replacingOccurrences(of: "__LIMIT__", with: String(loopLimit))
        p = p.replacingOccurrences(of: "__CASES__", with: list)
        p = p.replacingOccurrences(of: "__FN__", with: task.function)
        p = p.replacingOccurrences(of: "__CODE__", with: guardLoops(code))
        return p
    }

    private static let programTemplate: String = """
    (function(){
    var __lg = 0;
    function __g(){ if (++__lg > __LIMIT__) throw new Error("loop limit reached (endless loop?)"); return true; }
    function __eq(a, b){
      if (typeof a === "number" && typeof b === "number") { if (a !== a && b !== b) return true; return Math.abs(a - b) <= 1e-9 * Math.max(1, Math.abs(a), Math.abs(b)); }
      if (Array.isArray(a) || Array.isArray(b)) { if (!Array.isArray(a) || !Array.isArray(b) || a.length !== b.length) return false; for (var i = 0; i < a.length; i++) { if (!__eq(a[i], b[i])) return false; } return true; }
      if (a && b && typeof a === "object" && typeof b === "object") { var ka = Object.keys(a).sort(), kb = Object.keys(b).sort(); if (!__eq(ka, kb)) return false; for (var j = 0; j < ka.length; j++) { if (!__eq(a[ka[j]], b[ka[j]])) return false; } return true; }
      return a === b;
    }
    var __cases = __CASES__;
    var __out = { defined: false, passed: [], failure: null };
    var __fn;
    try {
      __fn = (function(){
    __CODE__
    ;
        return typeof __FN__ === "function" ? __FN__ : undefined;
      })();
    } catch (e) { __out.failure = "the code does not run: " + e; return JSON.stringify(__out); }
    if (typeof __fn !== "function") { __out.failure = "there is no function named __FN__"; return JSON.stringify(__out); }
    __out.defined = true;
    for (var c = 0; c < __cases.length; c++) {
      var args = JSON.parse(JSON.stringify(__cases[c][0]));
      var ok = false, got;
      __lg = 0;
      try { got = __fn.apply(null, args); ok = __eq(got, __cases[c][1]); } catch (e) { got = "an error: " + e; }
      __out.passed.push(ok);
      if (!ok && __out.failure === null) {
        var shown; try { shown = JSON.stringify(got); } catch (e2) { shown = String(got); }
        __out.failure = "__FN__(" + JSON.stringify(__cases[c][0]).slice(1, -1) + ") gave " + shown + " but should give " + JSON.stringify(__cases[c][1]);
      }
    }
    return JSON.stringify(__out);
    })()
    """

    public struct CaseReport: Equatable {
        public var passed: [Bool]
        public var failure: String?
        public var allPassed: Bool { !passed.isEmpty && passed.allSatisfy { $0 } }
    }

    /// Reads the program's JSON report; anything unreadable counts as every case failed.
    public static func parseReport(_ text: String?, count: Int) -> CaseReport {
        guard let text, let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return CaseReport(passed: [Bool](repeating: false, count: count), failure: "the program produced no result")
        }
        var passed: [Bool] = (obj["passed"] as? [Any])?.map { ($0 as? Bool) ?? false } ?? []
        if passed.count < count { passed += [Bool](repeating: false, count: count - passed.count) }
        return CaseReport(passed: Array(passed.prefix(count)), failure: obj["failure"] as? String)
    }

    // MARK: Results

    public struct TaskResult: Codable, Equatable, Sendable {
        public var id: String
        public var tier: BenchTask.Tier
        /// Every hidden test passed.
        public var passed: Bool
        /// …with the very first answer, before any repair.
        public var firstTry: Bool
        /// Hidden tests passed of the total (partial credit is shown, never counted as a pass).
        public var testsPassed: Int
        public var testsTotal: Int
        public var answers: Int
        public var seconds: Double
        public var note: String

        public init(id: String, tier: BenchTask.Tier, passed: Bool, firstTry: Bool, testsPassed: Int, testsTotal: Int, answers: Int, seconds: Double, note: String) {
            self.id = id
            self.tier = tier
            self.passed = passed
            self.firstTry = firstTry
            self.testsPassed = testsPassed
            self.testsTotal = testsTotal
            self.answers = answers
            self.seconds = seconds
            self.note = note
        }
    }

    public struct Run: Codable, Equatable, Sendable {
        public var version: Int
        public var engine: String
        public var date: Date
        public var results: [TaskResult]

        public var passed: Int { results.filter { $0.passed }.count }
        public var firstTry: Int { results.filter { $0.firstTry }.count }
        public var total: Int { results.count }
        public var rate: Double { total == 0 ? 0 : Double(passed) / Double(total) }
        public var complete: Bool { version == CodingBench.version && total == CodingBench.tasks.count }
        public var seconds: Double { results.reduce(0) { $0 + $1.seconds } }

        public func tier(_ tier: BenchTask.Tier) -> (passed: Int, total: Int) {
            let r: [TaskResult] = results.filter { $0.tier == tier }
            return (r.filter { $0.passed }.count, r.count)
        }

        public init(version: Int, engine: String, date: Date, results: [TaskResult]) {
            self.version = version
            self.engine = engine
            self.date = date
            self.results = results
        }
    }

    /// Proves the scorer itself works in this JavaScript engine before any measurement: a
    /// right answer must pass, a wrong one must fail and an endless loop must stop. Uses a
    /// made-up task that is not part of the benchmark.
    public static func scorerWorks(evaluate: (String) -> String?) -> Bool {
        let probe = BenchTask(id: "scorer-check", tier: .easy, function: "add", signature: "function add(a, b)", prompt: "Add a and b.",
                              examples: [BenchCase(args: "[1,2]", expected: "3")],
                              tests: [BenchCase(args: "[2,3]", expected: "5"), BenchCase(args: "[-1,1]", expected: "0")])
        let right: Bool = score(code: "function add(a, b) { return a + b; }", task: probe, evaluate: evaluate).allPassed
        let wrong: Bool = score(code: "function add(a, b) { return a - b; }", task: probe, evaluate: evaluate).allPassed
        let loop: CaseReport = score(code: "function add(a, b) { while (true) {} }", task: probe, evaluate: evaluate)
        return right && !wrong && !loop.allPassed && (loop.failure?.contains("loop limit") ?? false)
    }

    /// Scores one candidate on the hidden tests with `evaluate` (a JavaScript engine).
    public static func score(code: String, task: BenchTask, evaluate: (String) -> String?) -> CaseReport {
        if let broken = ruleBroken(code, task: task) {
            return CaseReport(passed: [Bool](repeating: false, count: task.tests.count), failure: broken)
        }
        return parseReport(evaluate(program(code: code, task: task, cases: task.tests)), count: task.tests.count)
    }

    /// Checks a candidate on the public examples (what a repair round may learn from).
    public static func check(code: String, task: BenchTask, evaluate: (String) -> String?) -> CaseReport {
        if let broken = ruleBroken(code, task: task) {
            return CaseReport(passed: [Bool](repeating: false, count: task.examples.count), failure: broken)
        }
        return parseReport(evaluate(program(code: code, task: task, cases: task.examples)), count: task.examples.count)
    }

    /// One task end to end: ask, check on the examples, repair from the examples, then score on
    /// the hidden tests. `ask` sends a prompt to the on-device model and returns its answer.
    public static func solve(_ task: BenchTask, ask: (String, Double) async -> String?, evaluate: (String) -> String?) async -> TaskResult {
        let started: Date = Date()
        var code: String = ""
        var answers: Int = 0
        var firstTry: Bool = false
        var note: String = ""
        var previous: String?
        var failure: String?
        for round in 0...repairRounds {
            let fresh: Bool = round == freshStartRound
            let temperature: Double = temperatures[Swift.min(round, temperatures.count - 1)]
            guard let answer = await ask(prompt(for: task, previous: previous, failure: failure, freshStart: fresh), temperature) else {
                note = "the model gave no answer"
                break
            }
            answers += 1
            code = extractCode(answer)
            let examples: CaseReport = check(code: code, task: task, evaluate: evaluate)
            if round == 0 {
                firstTry = score(code: code, task: task, evaluate: evaluate).allPassed
            }
            if examples.allPassed { break }
            previous = code
            failure = examples.failure ?? "it fails an example"
        }
        let final: CaseReport = code.isEmpty
            ? CaseReport(passed: [Bool](repeating: false, count: task.tests.count), failure: note)
            : score(code: code, task: task, evaluate: evaluate)
        if note.isEmpty { note = final.allPassed ? "" : (final.failure ?? "") }
        return TaskResult(id: task.id, tier: task.tier, passed: final.allPassed, firstTry: firstTry,
                          testsPassed: final.passed.filter { $0 }.count, testsTotal: task.tests.count,
                          answers: answers, seconds: Date().timeIntervalSince(started), note: note)
    }
}
