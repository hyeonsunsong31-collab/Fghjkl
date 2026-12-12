import KyoraCore
import Foundation
import os

/// Crash-loop protection.
///
/// Every launch writes the start-up step it is about to begin to Logs/startup.txt, at once and
/// synchronously, so the file says where the app was even after a kill that leaves no crash
/// report (the system watchdog, memory pressure). When the previous launch of this build died
/// before its start-up finished, this launch knows in which step: that step is skipped (at once
/// when a crash report was written, otherwise after the second time — stopping the app from
/// Swift Playground right after launch looks the same), the screen says so, and everything else
/// starts. The banner can switch the step back on. A new build gives every step a fresh chance.
@MainActor
enum StartupGuard {
    static let markerURL: URL = JarvisPaths.logs.appendingPathComponent("startup.txt")
    private static let disabledKey = "JarvisStartupDisabled"
    private static let buildKey = "JarvisStartupBuild"
    private static let strikesKey = "JarvisStartupStrikes"

    /// The step the previous launch was in when it died (nil when it started cleanly).
    private(set) static var previousFailure: String?
    /// The previous launch (of this build or an older one) ended before its start-up finished:
    /// this launch leaves out the optional heavy steps, so Kyora always comes up. The next
    /// launch that finishes its start-up is a normal one again.
    private(set) static var safeMode: Bool = false
    private static let optionalHeavySteps: Set<String> = ["brain activity", "voice model", "apple intelligence", "picture in picture"]
    /// Steps skipped in this launch because they ended an earlier launch of this build.
    private(set) static var disabled: Set<String> = []
    /// The step running now ("done" once start-up has finished).
    private(set) static var current = "launch"
    private static var begun = false
    /// Steps that load large models or data (the system may kill the app for memory there).
    private static let heavySteps: Set<String> = ["brain memory", "brain activity", "voice model", "deep think", "apple intelligence"]

    /// Arms the crash log and reads how the previous launch ended. Runs by itself on first use —
    /// which is early: SwiftUI creates the controller (and loads the brain) before the app
    /// delegate's launch callback.
    static func ensureBegun() {
        guard !begun else { return }
        begun = true
        CrashLog.install()
        begin(crashReported: CrashLog.previousReport != nil)
    }

    private static func begin(crashReported: Bool) {
        let build: String = BuildInfo.version
        let defaults = UserDefaults.standard
        if defaults.string(forKey: buildKey) != build {
            defaults.removeObject(forKey: disabledKey)
            defaults.removeObject(forKey: strikesKey)
            defaults.set(build, forKey: buildKey)
        }
        var steps = Set(defaults.stringArray(forKey: disabledKey) ?? [])
        if let text = try? String(contentsOf: markerURL, encoding: .utf8) {
            let lines: [String] = text.split(separator: "\n").map { String($0) }
            if lines.first == build, let last = lines.last, last != "done" {
                previousFailure = last
            }
            if let last = lines.last, last != "done", lines.count > 1 { safeMode = true }
        }
        // "launch" (before any step) and "running" (after the last one) name no step to skip.
        if let failed = previousFailure, failed != "launch", failed != "running" {
            var strikes: [String: Int] = defaults.dictionary(forKey: strikesKey) as? [String: Int] ?? [:]
            let count: Int = (strikes[failed] ?? 0) + 1
            strikes[failed] = count
            defaults.set(strikes, forKey: strikesKey)
            // Without a crash report the app was killed (memory, watchdog) or simply stopped from
            // Swift Playground: only steps heavy enough to be killed for are skipped, and only the
            // second time.
            let heavy: Bool = Self.heavySteps.contains(failed)
            if crashReported || (heavy && count >= 2) { steps.insert(failed) }
        }
        defaults.set(Array(steps).sorted(), forKey: disabledKey)
        disabled = steps
        current = "launch"
        try? (build + "\nlaunch\n").write(to: markerURL, atomically: true, encoding: .utf8)
        if let failed = previousFailure {
            let off: String = steps.sorted().joined(separator: ", ")
            Log.app.error("Startup guard: the previous launch ended during \(failed, privacy: .public); skipped now: \(off, privacy: .public)")
        }
    }

    /// Begin a start-up step: false when the step is switched off for this build.
    static func run(_ name: String) -> Bool {
        ensureBegun()
        if disabled.contains(name) {
            Log.app.error("Startup guard: skipping \(name, privacy: .public)")
            return false
        }
        if safeMode && optionalHeavySteps.contains(name) {
            Log.app.error("Startup guard: safe mode, leaving out \(name, privacy: .public)")
            return false
        }
        step(name)
        return true
    }

    /// Note the step about to start (on disk before it runs).
    static func step(_ name: String) {
        ensureBegun()
        current = name
        CrashLog.breadcrumb("startup: " + name)
        append(name)
        // CI only (`-JarvisCrashTest "brain activity"`): end the app in this step, to check that the
        // next launch skips it and says so.
        if UserDefaults.standard.string(forKey: "JarvisCrashTest") == name {
            fatalError("Kyora crash test in start-up step '\(name)'")
        }
    }

    static func isDisabled(_ name: String) -> Bool {
        ensureBegun()
        return disabled.contains(name)
    }

    /// Start-up has run cleanly for a while.
    static func finished() {
        ensureBegun()
        current = "done"
        append("done")
        Log.app.info("Startup guard: start-up finished")
    }

    /// The banner's "switch it back on" (takes effect now where possible, else at the next launch).
    static func enable(_ name: String) {
        disabled.remove(name)
        let defaults = UserDefaults.standard
        defaults.set(Array(disabled).sorted(), forKey: disabledKey)
        var strikes: [String: Int] = defaults.dictionary(forKey: strikesKey) as? [String: Int] ?? [:]
        strikes[name] = nil
        defaults.set(strikes, forKey: strikesKey)
    }

    private static func append(_ line: String) {
        guard let handle = try? FileHandle(forWritingTo: markerURL) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data((line + "\n").utf8))
    }
}
