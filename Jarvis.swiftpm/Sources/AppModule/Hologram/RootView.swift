import KyoraCore
import SwiftUI
import UIKit

/// The holographic HUD. When the 3D project space is open it becomes the
/// full-screen background (the workshop replaces the wallpaper), and every
/// panel floats above it.
struct RootView: View {
    @Environment(JarvisController.self) private var jarvis
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.openURL) private var openURL

    /// Sizes worked out once per layout pass from the window's geometry.
    private struct Layout {
        let size: CGSize
        let wide: Bool
        /// How much of the app the system keyboard still covers while typing.
        let overlap: CGFloat
        /// How far the content is lifted above a keyboard the host did not make room for.
        let lift: CGFloat
        /// The height of Kyora's own keyboard (0 when it is hidden).
        let ownKeyboard: CGFloat
        var usableHeight: CGFloat { size.height - ownKeyboard }
    }

    // The HUD is built from small named parts: Swift Playground type-checks each expression
    // under a tight memory limit, and one big body (with closures inside) does not fit it.
    var body: some View {
        GeometryReader { (geo: GeometryProxy) in
            hud(layout(geo))
        }
        .preferredColorScheme(.dark)
        .tint(Holo.cyan)
        // SwiftUI's own URL opener is the most reliable route out of a Swift Playground-hosted app.
        .onAppear { () -> Void in
            URLOpener.swiftUIOpen = openURL
        }
        // The input check: tap the status line under the chat.
        .sheet(isPresented: inputCheckBinding) { inputCheck }
    }

    private var inputCheck: some View {
        InputCheckView().environment(jarvis)
    }

    private func layout(_ geo: GeometryProxy) -> Layout {
        let size: CGSize = geo.size
        let wide: Bool = size.width > 760
        // While typing: if the keyboard keeps covering the bottom of the app (a host that does not
        // make room for it), the content is lifted above it.
        var overlap: CGFloat = 0
        var lift: CGFloat = 0
        if jarvis.typing {
            let covered: CGFloat = KeyboardWatcher.shared.overlap(with: geo.frame(in: .global))
            overlap = min(size.height * 0.55, covered)
            lift = KeyboardWatcher.shared.lift
        }
        // Kyora's own keyboard (when the system one does not appear): everything sits above it.
        var ownKeyboard: CGFloat = 0
        if KeyboardRouter.shared.visibleOnMainScreen {
            ownKeyboard = JarvisKeyboardView.height(width: size.width)
        }
        return Layout(size: size, wide: wide, overlap: overlap, lift: lift, ownKeyboard: ownKeyboard)
    }

    private func hud(_ l: Layout) -> some View {
        hudLayers(l)
            // The emergency wake button: in this window, above everything (no second window).
            // On a narrow screen the chat spans the width: the button sits above its input rows.
            .overlay(alignment: .bottomTrailing) { EmergencyWakeLayer(bottom: l.wide ? 116 : 160) }
            .padding(.bottom, l.ownKeyboard)
            .overlay(alignment: .bottom) { ownKeyboardView(l) }
            .animation(.easeOut(duration: 0.2), value: KeyboardRouter.shared.visibleOnMainScreen)
    }

    private func hudLayers(_ l: Layout) -> some View {
        ZStack {
            // Background: 3D workshop or animated hex field.
            backdrop(l)
            Scanlines(paused: jarvis.hudPaused).ignoresSafeArea()
            mainColumn(l)
            // Live vision and screen sharing, beside the command deck when the 3D space is open.
            visionLayer(l)
            // Side panels.
            panelLayer(l)
        }
        .erased()
    }

    @ViewBuilder
    private func backdrop(_ l: Layout) -> some View {
        if jarvis.spaceOpen {
            spaceView(l)
            if jarvis.handTrackingEnabled { HandOverlay().ignoresSafeArea() }
        } else {
            // Decoration pauses while typing so the keyboard always gets the main thread.
            HexBackdrop(paused: jarvis.hudPaused)
        }
    }

    private func spaceView(_ l: Layout) -> some View {
        let size: CGSize = l.size
        return ProjectSpaceView(scene: jarvis.scene) { (action: String, id: String) -> Void in
            contextAction(action, id)
        }
        .ignoresSafeArea()
        .onAppear { () -> Void in
            spaceAppeared(size)
        }
        .onChange(of: size) { (_: CGSize, newSize: CGSize) -> Void in
            jarvis.scene.framingInsets = Self.hudInsets(newSize)
        }
        .erased()
        .transition(.opacity)
    }

    private func spaceAppeared(_ size: CGSize) {
        jarvis.scene.framingInsets = Self.hudInsets(size)
        jarvis.scene.frameAll(animated: false)
    }

    private func mainColumn(_ l: Layout) -> some View {
        VStack(spacing: 10) {
            StatusBar()
            middle(l)
            bottomArea(wide: l.wide, height: l.size.height)
        }
        .padding(.horizontal, l.wide ? 18 : 10)
        .padding(.vertical, 8)
        .padding(.bottom, l.lift)
        .onChange(of: l.overlap) { (_: CGFloat, value: CGFloat) -> Void in
            KeyboardWatcher.shared.noteOverlap(value)
        }
        .erased()
    }

    @ViewBuilder
    private func middle(_ l: Layout) -> some View {
        if jarvis.spaceOpen {
            spaceDeck(l)
        } else if jarvis.typing {
            // The keyboard is up: the decoration folds away so the chat and the text
            // field always fit above the keyboard, on any screen size.
            Spacer(minLength: 0)
        } else {
            Spacer(minLength: 0)
            arcCore(l)
            wakeHintOrWave
            Spacer(minLength: 0)
        }
    }

    private func spaceDeck(_ l: Layout) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Spacer(minLength: 0)
            if l.wide {
                CommandDeck().frame(width: 300).frame(maxHeight: l.size.height * 0.62)
            }
        }
    }

    /// Tap: wake up / listen afresh (never sleep). Long press: go to sleep.
    private func arcCore(_ l: Layout) -> some View {
        let side: CGFloat = min(l.size.width, l.size.height) * (l.wide ? 0.34 : 0.5)
        return LiveArcCore(size: side)
            .onLongPressGesture(minimumDuration: 0.8) { () -> Void in
                jarvis.sleep()
            }
            .onTapGesture { () -> Void in
                jarvis.coreTapped()
            }
    }

    @ViewBuilder
    private var wakeHintOrWave: some View {
        if !jarvis.isAwake {
            wakeHint
        } else {
            LiveWaveform().frame(width: 220, height: 28)
        }
    }

    private var wakeHint: some View {
        let korean: Bool = jarvis.currentLanguage == .korean
        let text: String = korean ? "\"Wake up Kyora\" 라고 말씀하시거나 비상 웨이크 버튼을 누르십시오"
                                  : "Say \"Wake up Kyora\" or press the emergency wake button"
        // Hidden (layout kept) while the onboarding card sits on top of it.
        let hidden: Bool = jarvis.activePanel == .onboarding
        return Text(text)
            .font(Holo.mono(12))
            .foregroundStyle(Holo.ice.opacity(0.7))
            .multilineTextAlignment(.center)
            .opacity(hidden ? 0 : 1)
    }

    @ViewBuilder
    private func visionLayer(_ l: Layout) -> some View {
        if jarvis.vision.isOn || jarvis.screenShare.isSharing {
            visionWindow(l)
        }
    }

    private func visionWindow(_ l: Layout) -> some View {
        let beside: CGFloat = jarvis.spaceOpen && l.wide ? 318 : 0
        let edge: CGFloat = l.wide ? 18 : 10
        return VisionWindow()
            .padding(.top, 56)
            .padding(.trailing, beside + edge)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .erased()
            .transition(.opacity)
            .zIndex(4)
    }

    @ViewBuilder
    private func panelLayer(_ l: Layout) -> some View {
        if let panel = jarvis.activePanel {
            placedPanel(panel, l)
        }
    }

    private func placedPanel(_ panel: Panel, _ l: Layout) -> some View {
        let onboarding: Bool = panel == .onboarding
        let maxWidth: CGFloat = panelWidth(panel, wide: l.wide, width: l.size.width)
        let maxHeight: CGFloat = onboarding ? 620 : l.usableHeight * 0.82
        let place: Alignment = onboarding ? .center : .leading
        let move: AnyTransition = AnyTransition.move(edge: .leading).combined(with: .opacity)
        return panelView(panel)
            .frame(maxWidth: maxWidth, maxHeight: maxHeight)
            .padding(l.wide ? 24 : 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: place)
            .erased()
            .transition(move)
            .zIndex(5)
    }

    @ViewBuilder
    private func ownKeyboardView(_ l: Layout) -> some View {
        if KeyboardRouter.shared.visibleOnMainScreen {
            ownKeyboard(l)
        }
    }

    private func ownKeyboard(_ l: Layout) -> some View {
        let move: AnyTransition = AnyTransition.move(edge: .bottom).combined(with: .opacity)
        return JarvisKeyboardView()
            .frame(maxWidth: 1100)
            .frame(height: l.ownKeyboard)
            .padding(.horizontal, 6)
            .erased()
            .transition(move)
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

    private func bottomArea(wide: Bool, height: CGFloat) -> some View {
        bottomRow(wide: wide, height: height)
            .overlay(alignment: .topTrailing) { narrowPlayer(wide: wide) }
            .overlay(alignment: .bottomLeading) { narrowDeck(wide: wide) }
        .erased()
    }

    private func bottomRow(wide: Bool, height: CGFloat) -> some View {
        HStack(alignment: .bottom, spacing: 10) {
            chatColumn(wide: wide, height: height)
            if wide {
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 8) {
                    MiniPlayer()
                    PresenceTile().frame(width: 160, height: 90)
                }
            }
        }
    }

    private func chatColumn(wide: Bool, height: CGFloat) -> some View {
        let compact: Bool = jarvis.spaceOpen && !wide
        let cardsHeight: CGFloat = height * 0.3
        return VStack(alignment: .leading, spacing: 8) {
            if !jarvis.typing { TurnCards().frame(maxHeight: cardsHeight, alignment: .bottom) }
            ChatHologram(compact: compact)
        }
        .frame(maxWidth: wide ? 640 : .infinity)
    }

    @ViewBuilder
    private func narrowPlayer(wide: Bool) -> some View {
        if !wide { MiniPlayer().offset(y: -70) }
    }

    @ViewBuilder
    private func narrowDeck(wide: Bool) -> some View {
        if jarvis.spaceOpen && !wide {
            CommandDeck().frame(height: 220).offset(y: -260)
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
