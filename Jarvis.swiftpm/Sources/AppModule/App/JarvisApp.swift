import KyoraCore
import SwiftUI
import UIKit

@main
struct JarvisApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    /// Built right after the first frame (behind `LaunchView`), never before it: a slow start
    /// then shows Kyora's own start screen instead of a blank one, and iPadOS cannot end the
    /// app for failing to draw in time.
    @State private var jarvis: JarvisController?
    /// A kyora:// link that arrived while Kyora was still starting.
    @State private var pendingURL: URL?

    init() {
        LaunchTimer.markAppStart()
    }

    // Small named parts: Swift Playground type-checks each expression under a tight memory
    // limit, and one big Scene body with closures inside does not fit it.
    var body: some Scene {
        WindowGroup {
            rootContent
        }
        .onChange(of: scenePhase) { (_: ScenePhase, phase: ScenePhase) -> Void in
            phaseChanged(phase)
        }
    }

    private var rootContent: some View {
        Group { mainOrLaunch }
            .onOpenURL { (url: URL) -> Void in
                openLink(url)
            }
    }

    @ViewBuilder
    private var mainOrLaunch: some View {
        if let jarvis {
            mainView(jarvis)
        } else {
            launchView
        }
    }

    private var launchView: some View {
        LaunchView()
            .task { await buildController() }
    }

    private func mainView(_ jarvis: JarvisController) -> some View {
        let root: some View = RootView()
            // CI: emulate a narrow window (the Swift Playground preview pane, Split View).
            .frame(maxWidth: Self.testWidth)
            .environment(jarvis)
        // The hidden system volume slider (the only way an app can set the volume) needs
        // a window: the app's own one. No other window is ever created.
        let reader: WindowReader = WindowReader(onWindow: Self.windowReady)
        return root
            .background(reader)
            .onAppear { () -> Void in
                Self.started(jarvis)
            }
    }

    private static func windowReady(_ window: UIWindow) {
        DeviceControls.installVolumeView(in: window)
        KeyboardWatcher.shared.start(window: window)
        let size: CGSize = window.bounds.size
        InputDiagnostics.shared.note("Window \(Int(size.width))×\(Int(size.height)) pt")
    }

    private static func started(_ jarvis: JarvisController) {
        jarvis.start()
        LaunchTimer.markReady()
    }

    private func openLink(_ url: URL) {
        if let jarvis { handle(url, jarvis: jarvis) } else { pendingURL = url }
    }

    private func phaseChanged(_ phase: ScenePhase) {
        guard let jarvis else { return }
        switch phase {
        case .active:
            // First launch starts everything; every return to the foreground re-checks listening.
            jarvis.appBecameActive()
        case .background:
            jarvis.saveBrain()
            jarvis.scene.save()
        default:
            break
        }
    }

    /// `-JarvisNarrowWidth 400` lays the app out in a window that narrow (tests); otherwise full width.
    static var testWidth: CGFloat {
        let width = UserDefaults.standard.double(forKey: "JarvisNarrowWidth")
        return width > 0 ? CGFloat(width) : .infinity
    }

    /// kyora://wake · kyora://ask?text=… · kyora://open3d · kyora://bridge?status=…
    /// Builds the controller once the start screen is on the display.
    @MainActor
    private func buildController() async {
        LaunchTimer.markFirstFrame()
        // Let the start screen reach the display before the heavy work begins.
        try? await Task.sleep(nanoseconds: 60_000_000)
        let started: Date = Date()
        let controller: JarvisController = JarvisController.shared
        LaunchTimer.markController(seconds: Date().timeIntervalSince(started))
        jarvis = controller
        if let url = pendingURL {
            pendingURL = nil
            handle(url, jarvis: controller)
        }
    }

    private func handle(_ url: URL, jarvis: JarvisController) {
        // kyora:// (and the older jarvis:// links in shortcuts made before the rename).
        let scheme: String = url.scheme ?? ""
        guard scheme == "kyora" || scheme == "jarvis" else { return }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        switch url.host {
        case "wake":
            jarvis.wake(source: .shortcut)
        case "ask":
            if let text = items.first(where: { $0.name == "text" })?.value, !text.isEmpty {
                jarvis.submit(text, modality: .shortcut)
            } else {
                jarvis.wake(source: .shortcut)
            }
        case "open3d":
            jarvis.wake(source: .shortcut, speak: false)
            jarvis.setSpaceOpen(true)
        case "sleep":
            jarvis.sleep()
        case "bridge":
            let status = items.first(where: { $0.name == "status" })?.value ?? "success"
            jarvis.statusNote = "Kyora Bridge: \(status)"
        default:
            jarvis.wake(source: .shortcut)
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Usually already done: SwiftUI creates the controller before this callback.
        StartupGuard.ensureBegun()
        CrashLog.breadcrumb("launch")
        BackgroundTasks.register()
        UIDevice.current.isBatteryMonitoringEnabled = true
        return true
    }
}

/// Gives access to the app's window once SwiftUI has put the view in it.
struct WindowReader: UIViewRepresentable {
    let onWindow: (UIWindow) -> Void

    func makeUIView(context: Context) -> WindowProbeView {
        let v = WindowProbeView()
        v.isUserInteractionEnabled = false
        v.onWindow = onWindow
        return v
    }

    func updateUIView(_ uiView: WindowProbeView, context: Context) {}

    final class WindowProbeView: UIView {
        var onWindow: ((UIWindow) -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let window {
                let callback = onWindow
                DispatchQueue.main.async { callback?(window) }
            }
        }
    }
}

/// Kyora's own start screen: drawn on the first frame, while the controller is being built.
/// It names the build (so it is clear which version is running) and, when the previous launch
/// did not finish, how it ended.
struct LaunchView: View {
    private var previousLaunch: String? {
        if let report = CrashLog.previousReport {
            let first: String = report.split(separator: "\n").prefix(2).joined(separator: " · ")
            return "지난 실행이 비정상 종료됨 · Previous session crashed:\n" + first
        }
        if let step = StartupGuard.previousFailure, step != "launch", step != "running" {
            return "지난 실행이 '\(step)' 단계에서 끝남 · Previous launch ended in '\(step)'"
        }
        return nil
    }

    var body: some View {
        ZStack {
            Color(red: 0.02, green: 0.05, blue: 0.10).ignoresSafeArea()
            VStack(spacing: 14) {
                Text("K.Y.O.R.A")
                    .font(.system(size: 34, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color(red: 0.0, green: 0.9, blue: 1.0))
                Text("Starting · 시작하는 중")
                    .font(.system(size: 14, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.7))
                ProgressView()
                    .tint(Color(red: 0.0, green: 0.9, blue: 1.0))
                Text(BuildInfo.label)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.45))
                if let note = previousLaunch {
                    Text(note)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Color(red: 1.0, green: 0.75, blue: 0.3))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
            }
        }
    }
}

