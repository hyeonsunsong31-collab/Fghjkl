import SwiftUI
import UIKit

/// The holographic HUD. When the 3D project space is open it becomes the
/// full-screen background (the workshop replaces the wallpaper), and every
/// panel floats above it.
struct RootView: View {
    @Environment(JarvisController.self) private var jarvis
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.openURL) private var openURL

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > 760
            // While typing: if the keyboard keeps covering the bottom of the app (a host that does not
            // make room for it), the content is lifted above it.
            let overlap: CGFloat = jarvis.typing ? min(geo.size.height * 0.55, KeyboardWatcher.shared.overlap(with: geo.frame(in: .global))) : 0
            let lift: CGFloat = jarvis.typing ? KeyboardWatcher.shared.lift : 0
            // Jarvis' own keyboard (when the system one does not appear): everything sits above it.
            let ownKeyboard: CGFloat = KeyboardRouter.shared.visibleOnMainScreen ? JarvisKeyboardView.height(width: geo.size.width) : 0
            let usableHeight: CGFloat = geo.size.height - ownKeyboard
            ZStack {
                // Background: 3D workshop or animated hex field.
                if jarvis.spaceOpen {
                    ProjectSpaceView(scene: jarvis.scene) { action, id in contextAction(action, id) }
                        .ignoresSafeArea()
                        .transition(.opacity)
                        .onAppear {
                            jarvis.scene.framingInsets = Self.hudInsets(geo.size)
                            jarvis.scene.frameAll(animated: false)
                        }
                        .onChange(of: geo.size) { _, size in jarvis.scene.framingInsets = Self.hudInsets(size) }
                    if jarvis.handTrackingEnabled { HandOverlay().ignoresSafeArea() }
                } else {
                    // Decoration pauses while typing so the keyboard always gets the main thread.
                    HexBackdrop(paused: jarvis.hudPaused)
                }
                Scanlines(paused: jarvis.hudPaused).ignoresSafeArea()

                VStack(spacing: 10) {
                    StatusBar()
                    if jarvis.spaceOpen {
                        HStack(alignment: .top, spacing: 10) {
                            Spacer(minLength: 0)
                            if wide {
                                CommandDeck().frame(width: 300).frame(maxHeight: geo.size.height * 0.62)
                            }
                        }
                    } else if jarvis.typing {
                        // The keyboard is up: the decoration folds away so the chat and the text
                        // field always fit above the keyboard, on any screen size.
                        Spacer(minLength: 0)
                    } else {
                        Spacer(minLength: 0)
                        // Tap: wake up / listen afresh (never sleep). Long press: go to sleep.
                        LiveArcCore(size: min(geo.size.width, geo.size.height) * (wide ? 0.34 : 0.5))
                            .onLongPressGesture(minimumDuration: 0.8) { jarvis.sleep() }
                            .onTapGesture { jarvis.coreTapped() }
                        if !jarvis.isAwake {
                            Text(jarvis.currentLanguage == .korean ? "\"Wake up Jarvis\" 라고 말씀하시거나 비상 웨이크 버튼을 누르십시오"
                                                                   : "Say \"Wake up Jarvis\" or press the emergency wake button")
                                .font(Holo.mono(12)).foregroundStyle(Holo.ice.opacity(0.7)).multilineTextAlignment(.center)
                                // Hidden (layout kept) while the onboarding card sits on top of it.
                                .opacity(jarvis.activePanel == .onboarding ? 0 : 1)
                        } else {
                            LiveWaveform().frame(width: 220, height: 28)
                        }
                        Spacer(minLength: 0)
                    }
                    bottomArea(wide: wide, height: geo.size.height)
                }
                .padding(.horizontal, wide ? 18 : 10)
                .padding(.vertical, 8)
                .padding(.bottom, lift)
                .onChange(of: overlap) { _, value in KeyboardWatcher.shared.noteOverlap(value) }

                // Live vision and screen sharing, beside the command deck when the 3D space is open.
                if jarvis.vision.isOn || jarvis.screenShare.isSharing {
                    VisionWindow()
                        .padding(.top, 56)
                        .padding(.trailing, (jarvis.spaceOpen && wide ? 318 : 0) + (wide ? 18 : 10))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .transition(.opacity)
                        .zIndex(4)
                }

                // Side panels.
                if let panel = jarvis.activePanel {
                    panelView(panel)
                        .frame(maxWidth: panelWidth(panel, wide: wide, width: geo.size.width),
                               maxHeight: panel == .onboarding ? 620 : usableHeight * 0.82)
                        .padding(wide ? 24 : 10)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: panel == .onboarding ? .center : .leading)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                        .zIndex(5)
                }
            }
            // The emergency wake button: in this window, above everything (no second window).
            // On a narrow screen the chat spans the width: the button sits above its input rows.
            .overlay(alignment: .bottomTrailing) { EmergencyWakeLayer(bottom: wide ? 116 : 160) }
            .padding(.bottom, ownKeyboard)
            .overlay(alignment: .bottom) {
                if KeyboardRouter.shared.visibleOnMainScreen {
                    JarvisKeyboardView()
                        .frame(maxWidth: 1100)
                        .frame(height: ownKeyboard)
                        .padding(.horizontal, 6)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.2), value: KeyboardRouter.shared.visibleOnMainScreen)
        }
        .preferredColorScheme(.dark)
        .tint(Holo.cyan)
        // SwiftUI's own URL opener is the most reliable route out of a Swift Playground-hosted app.
        .onAppear { URLOpener.swiftUIOpen = openURL }
        // The input check: tap the status line under the chat.
        .sheet(isPresented: inputCheckBinding) { InputCheckView().environment(jarvis) }
    }

    private var inputCheckBinding: Binding<Bool> {
        Binding(get: { jarvis.showInputCheck }, set: { jarvis.showInputCheck = $0 })
    }

    /// Screen area the HUD covers while the 3D space is open (status bar, command deck,
    /// option cards and chat), so new objects are framed where they stay visible.
    static func hudInsets(_ size: CGSize) -> UIEdgeInsets {
        let wide = size.width > 760
        return UIEdgeInsets(top: 64, left: 0,
                            bottom: size.height * (wide ? 0.33 : 0.52),
                            right: wide ? 336 : 0)
    }

    @ViewBuilder
    private func bottomArea(wide: Bool, height: CGFloat) -> some View {
        HStack(alignment: .bottom, spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                if !jarvis.typing { TurnCards().frame(maxHeight: height * 0.3, alignment: .bottom) }
                ChatHologram(compact: jarvis.spaceOpen && !wide)
            }
            .frame(maxWidth: wide ? 640 : .infinity)
            if wide {
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 8) {
                    MiniPlayer()
                    PresenceTile().frame(width: 160, height: 90)
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            if !wide { MiniPlayer().offset(y: -70) }
        }
        .overlay(alignment: .bottomLeading) {
            if jarvis.spaceOpen && !wide {
                CommandDeck().frame(height: 220).offset(y: -260)
            }
        }
    }

    private func panelWidth(_ panel: Panel, wide: Bool, width: CGFloat) -> CGFloat {
        if panel == .onboarding { return 560 }
        if !wide { return .infinity }
        let wideKind: Bool = panel == .studio || panel == .video
        let share: CGFloat = wideKind ? 0.7 : 0.55
        let cap: CGFloat = wideKind ? 900 : 640
        return min(cap, width * share)
    }

    @ViewBuilder
    private func panelView(_ panel: Panel) -> some View {
        switch panel {
        case .history: HistoryPanel()
        case .brain: BrainPanel()
        case .settings: SettingsPanel()
        case .browser: BrowserPanel()
        case .help: HelpPanel()
        case .onboarding: OnboardingPanel()
        case .studio: StudioPanel()
        case .video: VideoPanel()
        }
    }

    private func contextAction(_ action: String, _ id: String) {
        jarvis.scene.select(id: id)
        if action == "clone" { jarvis.submit(jarvis.currentLanguage == .korean ? "복제해" : "clone it", modality: .button) }
        else if action == "delete" { jarvis.submit(jarvis.currentLanguage == .korean ? "삭제해" : "delete it", modality: .button) }
        else if action.hasPrefix("color:") { jarvis.scene.recolor(["target": "current"], color: String(action.dropFirst(6))) }
    }
}
