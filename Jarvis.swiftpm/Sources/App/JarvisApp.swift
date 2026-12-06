import SwiftUI
import UIKit

@main
struct JarvisApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @State private var jarvis = JarvisController.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                // CI: emulate a narrow window (the Swift Playground preview pane, Split View).
                .frame(maxWidth: Self.testWidth)
                .environment(jarvis)
                // The hidden system volume slider (the only way an app can set the volume) needs
                // a window: the app's own one. No other window is ever created.
                .background(WindowReader { window in
                    DeviceControls.installVolumeView(in: window)
                    KeyboardWatcher.shared.start(window: window)
                    let size = window.bounds.size
                    InputDiagnostics.shared.note("Window \(Int(size.width))×\(Int(size.height)) pt")
                })
                .onOpenURL { url in handle(url) }
                .onAppear { jarvis.start() }
        }
        .onChange(of: scenePhase) { _, phase in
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
    }

    /// `-JarvisNarrowWidth 400` lays the app out in a window that narrow (tests); otherwise full width.
    static var testWidth: CGFloat {
        let width = UserDefaults.standard.double(forKey: "JarvisNarrowWidth")
        return width > 0 ? CGFloat(width) : .infinity
    }

    /// kyora://wake · kyora://ask?text=… · kyora://open3d · kyora://bridge?status=…
    private func handle(_ url: URL) {
        // kyora:// (and the older jarvis:// links in shortcuts made before the rename).
        guard url.scheme == "kyora" || url.scheme == "jarvis" else { return }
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
