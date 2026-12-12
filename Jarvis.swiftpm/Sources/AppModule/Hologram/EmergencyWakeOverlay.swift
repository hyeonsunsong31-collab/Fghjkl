import KyoraCore
import SwiftUI
import UIKit
import os

/// The **emergency wake button** (requirement 9), drawn inside the app's own window on top of
/// every panel and the 3D space. (Outside the app, iOS forbids overlays: the AssistiveTouch
/// shortcut and the PiP hologram take over — see the guide.)
///
/// It used to live in a separate, full-screen, transparent window above the app that passed
/// touches through everywhere except the button. On a device that extra window can receive the
/// touches meant for the app — Swift Playground hosts the app's windows remotely and routes a
/// touch to the topmost window — which left the text field and the buttons dead while every test
/// that only asked UIKit's hit-testing passed. Now there is one window and nothing above it.
struct EmergencyWakeLayer: View {
    @Environment(JarvisController.self) private var jarvis
    /// Distance from the bottom: above the chat's input rows and status line.
    var bottom: CGFloat = 116

    var body: some View {
        // Out of the way while typing (the keyboard needs the room; Kyora is awake anyway).
        if !jarvis.typing {
            EmergencyWakeButton()
                .frame(width: 64, height: 64)
                .padding(.trailing, 14)
                .padding(.bottom, bottom)
                .transition(.opacity)
                .onAppear { Self.logPlacement() }
        }
    }

    /// The windows of the app (system keyboard windows aside): logged for the CI smoke test.
    private static func logPlacement() {
        var kinds: [String] = []
        for scene in UIApplication.shared.connectedScenes {
            guard let ws = scene as? UIWindowScene else { continue }
            for window in ws.windows {
                let kind = String(describing: type(of: window))
                if kind.contains("Keyboard") || kind.contains("TextEffects") { continue }
                kinds.append(kind)
            }
        }
        let list: String = kinds.joined(separator: ",")
        Log.agent.info("Emergency button: in the app's own window (windows \(kinds.count, privacy: .public): \(list, privacy: .public))")
    }
}

struct EmergencyWakeButton: View {
    @Environment(JarvisController.self) private var jarvis
    @State private var pulse = false

    var body: some View {
        Button {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            jarvis.emergencyWake()
        } label: {
            ZStack {
                Circle().fill(RadialGradient(colors: [Holo.amber.opacity(0.95), Holo.red.opacity(0.75)], center: .center, startRadius: 2, endRadius: 30))
                Circle().strokeBorder(Color.white.opacity(0.85), lineWidth: 2)
                Circle().strokeBorder(Holo.amber, lineWidth: 2).scaleEffect(pulse ? 1.45 : 1).opacity(pulse ? 0 : 0.9)
                Image(systemName: jarvis.isAwake ? "waveform.circle.fill" : "power")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 58, height: 58)
            .contentShape(Circle())
            .holoGlow(Holo.amber, radius: 10)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Emergency wake · 비상 웨이크")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) { pulse = true }
        }
    }
}
