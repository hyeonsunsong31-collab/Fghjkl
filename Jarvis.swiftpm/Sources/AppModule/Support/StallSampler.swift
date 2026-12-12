import KyoraCore
import Foundation
#if canImport(Darwin)
import Darwin
#endif
import os

/// Evidence for freezes: when the main thread (touches, keyboard, speech callbacks) stops
/// responding for more than a moment, a watchdog thread asks it — with a signal — for its call
/// stack and writes it to the log and to Files › Kyora › Logs › stalls.txt. A freeze that only
/// happens on one device then shows exactly which code held the main thread.
///
/// Off while a debugger is attached (the signal would stop the app in the debugger).
final class StallSampler: @unchecked Sendable {
    static let shared = StallSampler()

    // Filled by the signal handler: allocated up front, never inside the handler.
    fileprivate static let frames: UnsafeMutablePointer<UnsafeMutableRawPointer?> = {
        let p = UnsafeMutablePointer<UnsafeMutableRawPointer?>.allocate(capacity: 96)
        p.initialize(repeating: nil, count: 96)
        return p
    }()
    nonisolated(unsafe) fileprivate static var frameCount: Int32 = 0
    nonisolated(unsafe) fileprivate static var sampleReady: Int32 = 0

    private let lock = NSLock()
    private var mainThread: pthread_t?
    private var lastBeat: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()
    private var lastSampleTime: CFAbsoluteTime = 0
    private var started = false
    private var reports: [String] = []

    /// The latest stall reports (newest first), for the self-check and diagnostics.
    var recentReports: [String] {
        lock.lock(); defer { lock.unlock() }
        return reports
    }

    var logURL: URL { JarvisPaths.logs.appendingPathComponent("stalls.txt") }

    /// Call on the main thread once at launch.
    func start() {
        guard Thread.isMainThread, !started else { return }
        started = true
        mainThread = pthread_self()
        _ = Self.frames
        Self.frameCount = 0
        Self.sampleReady = 0
        guard !Self.debuggerAttached() else {
            Log.agent.info("Stall sampler: off (debugger attached)")
            return
        }
        signal(SIGUSR2) { _ in
            StallSampler.frameCount = backtrace(StallSampler.frames, 96)
            StallSampler.sampleReady = 1
        }
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.beat() }
        RunLoop.main.add(timer, forMode: .common)
        let thread = Thread { [weak self] in self?.watch() }
        thread.name = "jarvis.stall-sampler"
        thread.qualityOfService = .utility
        thread.start()
        Log.agent.info("Stall sampler: watching the main thread")
    }

    private func beat() {
        lock.lock(); lastBeat = CFAbsoluteTimeGetCurrent(); lock.unlock()
    }

    private func watch() {
        while true {
            Thread.sleep(forTimeInterval: 0.25)
            lock.lock()
            let now = CFAbsoluteTimeGetCurrent()
            let stuck = now - lastBeat
            let recent = now - lastSampleTime
            lock.unlock()
            guard stuck > 1.2, recent > 6, let main = mainThread else { continue }
            lock.lock(); lastSampleTime = now; lock.unlock()
            Self.sampleReady = 0
            pthread_kill(main, SIGUSR2)
            var waited = 0
            while Self.sampleReady == 0 && waited < 50 {
                Thread.sleep(forTimeInterval: 0.01)
                waited += 1
            }
            guard Self.sampleReady == 1 else { continue }
            record(stuckFor: stuck, frames: symbols())
        }
    }

    private func symbols() -> [String] {
        let count = Int(max(0, min(96, Self.frameCount)))
        guard count > 0, let names = backtrace_symbols(Self.frames, Int32(count)) else { return [] }
        defer { free(names) }
        var out: [String] = []
        for i in 0..<count {
            guard let name = names[i] else { continue }
            // "12  Kyora  0x0000000104a1c2d4  $s6Jarvis…  + 120" → keep image and symbol.
            let parts = String(cString: name).split(separator: " ", omittingEmptySubsequences: true)
            if parts.count >= 4 {
                out.append("\(parts[1]) \(parts[3...].joined(separator: " "))")
            } else {
                out.append(String(cString: name))
            }
        }
        // Skip the sampler's own frames (the signal trampoline and handler).
        if let tramp = out.firstIndex(where: { $0.contains("_sigtramp") }) { out.removeFirst(tramp + 1) }
        return out
    }

    private func record(stuckFor seconds: Double, frames: [String]) {
        let secs = String(format: "%.1f", seconds)
        let step: String = CrashLog.lastBreadcrumb
        let top = frames.prefix(28).joined(separator: "\n")
        let report = "Main thread stuck \(secs)s (last step: \(step))\n\(top)"
        lock.lock()
        reports.insert(report, at: 0)
        if reports.count > 5 { reports.removeLast(reports.count - 5) }
        lock.unlock()
        Log.agent.error("Stall sample: main thread stuck \(secs, privacy: .public)s; last step \(step, privacy: .public)")
        for (i, f) in frames.prefix(28).enumerated() {
            Log.agent.error("Stall frame \(i, privacy: .public): \(f, privacy: .public)")
        }
        let stamp = ISO8601DateFormatter().string(from: Date())
        let entry = "[\(stamp)] \(report)\n\n"
        if let handle = try? FileHandle(forWritingTo: logURL) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(entry.utf8))
            try? handle.close()
        } else {
            try? entry.write(to: logURL, atomically: true, encoding: .utf8)
        }
    }

    /// Is a debugger attached (P_TRACED)?
    private static func debuggerAttached() -> Bool {
        var info = kinfo_proc()
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        var size = MemoryLayout<kinfo_proc>.stride
        let result = sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0)
        guard result == 0 else { return false }
        return (info.kp_proc.p_flag & P_TRACED) != 0
    }
}
