import KyoraCore
import Foundation
import os

/// Where launch time goes: app start → Kyora's start screen → the controller built (with its
/// parts) → the HUD on screen. Logged, noted in the input diagnostics (Files › Kyora › Logs ›
/// input.txt) and kept for the self-check, so a slow start can be traced on the device itself.
@MainActor
enum LaunchTimer {
    private static var appStart: Date?
    private static var firstFrame: Double?
    private static var controller: Double?
    private static var steps: [String] = []
    /// The finished launch line, empty until the HUD is on screen.
    private(set) static var summary: String = ""

    static func markAppStart() {
        if appStart == nil { appStart = Date() }
    }

    static func markFirstFrame() {
        firstFrame = elapsed()
    }

    static func markController(seconds: Double) {
        controller = seconds
    }

    /// One part of the controller's construction, timed from `mark` (which moves on).
    static func step(_ name: String, since mark: inout Date) {
        let now: Date = Date()
        steps.append(name + " " + format(now.timeIntervalSince(mark)))
        mark = now
    }

    static func markReady() {
        guard summary.isEmpty else { return }
        let parts: String = steps.joined(separator: ", ")
        summary = "Launch: start screen " + format(firstFrame) + " · controller " + format(controller)
            + " (" + parts + ") · ready " + format(elapsed())
        Log.agent.info("\(summary, privacy: .public)")
        InputDiagnostics.shared.note(summary)
    }

    private static func elapsed() -> Double? {
        guard let appStart else { return nil }
        return Date().timeIntervalSince(appStart)
    }

    private static func format(_ seconds: Double?) -> String {
        guard let seconds else { return "?" }
        return String(format: "%.2fs", seconds)
    }
}
