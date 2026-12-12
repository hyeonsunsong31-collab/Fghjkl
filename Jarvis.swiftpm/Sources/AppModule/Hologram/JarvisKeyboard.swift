import KyoraCore
import SwiftUI
import UIKit
import Observation
import os

/// Where Kyora's own keyboard types: the focused field's text and what "send" does with it.
struct KeyboardTarget {
    let id: String
    let text: Binding<String>
    let submit: (String) -> Void
}

/// Kyora's own on-screen keyboard. Apps run from Swift Playground on iPadOS 27 get no system
/// keyboard at all (the field shows its cursor, but no keyboard appears; Apple has confirmed the
/// incompatibility), so text input cannot depend on it. When a field is focused and the system
/// keyboard has not appeared shortly after, this keyboard appears and types into the field —
/// Korean (two-set, composed into syllables), English, numbers and symbols, paste, send.
@MainActor
final class KeyboardRouter {
    static let shared = KeyboardRouter()

    /// Kyora's keyboard is on screen.
    private(set) var visible: Bool {
        get { access(keyPath: \.visible); return _visible }
        set { withMutation(keyPath: \.visible) { _visible = newValue } }
    }
    private var _visible: Bool = false
    /// The field it types into.
    private(set) var targetID: String? {
        get { access(keyPath: \.targetID); return _targetID }
        set { withMutation(keyPath: \.targetID) { _targetID = newValue } }
    }
    private var _targetID: String?
    private(set) var layout: KeyboardLayouts.Layout {
        get { access(keyPath: \.layout); return _layout }
        set { withMutation(keyPath: \.layout) { _layout = newValue } }
    }
    private var _layout: KeyboardLayouts.Layout = .korean
    private(set) var shifted: Bool {
        get { access(keyPath: \.shifted); return _shifted }
        set { withMutation(keyPath: \.shifted) { _shifted = newValue } }
    }
    private var _shifted: Bool = false
    /// Where some keys are (window points), for the CI touch test.
    var keyFrames: [String: CGRect] = [:]

    private var target: KeyboardTarget?
    private var editor = KeyboardTextEditor()
    private var autoTask: Task<Void, Never>?
    private var hideTask: Task<Void, Never>?
    private var lastKeyPress = Date.distantPast
    private var letters: KeyboardLayouts.Layout = .korean

    nonisolated static let modeKey = "JarvisOwnKeyboard"
    /// Fields inside a sheet: the sheet shows the keyboard itself (the main screen's is behind it).
    static let sheetTargets: Set<String> = ["input-check"]

    /// Kyora's keyboard belongs on the main screen now (not in a sheet).
    var visibleOnMainScreen: Bool { visible && !Self.sheetTargets.contains(targetID ?? "") }
    /// Kyora's keyboard belongs in the sheet with this field.
    func visibleInSheet(_ id: String) -> Bool { visible && targetID == id }
    private static let missingKey = "JarvisSystemKeyboardMissing"
    private static let worksKey = "JarvisSystemKeyboardWorks"
    /// Also a launch argument for tests (`-JarvisKeyboardLayout english`).
    private static let layoutKey = "JarvisKeyboardLayout"

    private init() {
        if let saved = UserDefaults.standard.string(forKey: Self.layoutKey).flatMap(KeyboardLayouts.Layout.init(rawValue:)), saved != .symbols {
            layout = saved
            letters = saved
        }
    }

    /// "auto" (when the system keyboard does not appear), "always" or "off".
    var mode: String { UserDefaults.standard.string(forKey: Self.modeKey) ?? "auto" }

    /// The system keyboard did not appear earlier on this iPadOS version — or this is iPadOS 27,
    /// where apps run from Swift Playground get none — and has not appeared since: no need to wait.
    private var systemKeyboardMissing: Bool {
        let version: String = UIDevice.current.systemVersion
        let defaults = UserDefaults.standard
        if defaults.string(forKey: Self.missingKey) == version { return true }
        let major: Int = Int(version.split(separator: ".").first ?? "0") ?? 0
        return major >= 27 && defaults.string(forKey: Self.worksKey) != version
    }

    // MARK: Fields

    /// A text field gained focus.
    func focus(_ target: KeyboardTarget) {
        self.target = target
        targetID = target.id
        hideTask?.cancel()
        scheduleAutoShow()
    }

    /// A text field lost focus: the keyboard goes away unless typing goes on.
    func blur(_ id: String) {
        guard targetID == id else { return }
        autoTask?.cancel()
        hideTask?.cancel()
        hideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled, self.targetID == id else { return }
            if Date().timeIntervalSince(self.lastKeyPress) > 1.2 { self.hide(resign: false) }
        }
    }

    /// The field's view went away.
    func detach(_ id: String) {
        guard targetID == id else { return }
        autoTask?.cancel()
        target = nil
        targetID = nil
        visible = false
    }

    /// The ⌨︎ button: show or hide Kyora's keyboard for this field.
    func toggle(for target: KeyboardTarget) {
        if visible && targetID == target.id {
            hide(resign: false)
        } else {
            self.target = target
            targetID = target.id
            show(reason: "the keyboard button")
        }
    }

    /// The system keyboard appeared (it works here): Kyora's keyboard steps aside.
    func systemKeyboardAppeared() {
        UserDefaults.standard.removeObject(forKey: Self.missingKey)
        UserDefaults.standard.set(UIDevice.current.systemVersion, forKey: Self.worksKey)
        autoTask?.cancel()
        if visible && mode != "always" {
            visible = false
            InputDiagnostics.shared.note("System keyboard appeared: Kyora keyboard hidden")
        }
    }

    private func scheduleAutoShow() {
        autoTask?.cancel()
        let mode: String = self.mode
        if mode == "off" { return }
        if mode == "always" || systemKeyboardMissing {
            show(reason: mode == "always" ? "always on" : "no system keyboard on this iPadOS")
            return
        }
        autoTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled, self.target != nil, !self.visible else { return }
            if KeyboardWatcher.shared.softwareKeyboardShown { return }
            UserDefaults.standard.set(UIDevice.current.systemVersion, forKey: Self.missingKey)
            self.show(reason: "the system keyboard did not appear")
        }
    }

    func show(reason: String) {
        guard target != nil else { return }
        if !visible {
            visible = true
            InputDiagnostics.shared.note("Kyora keyboard shown (\(reason)) for \(targetID ?? "?")")
            Log.agent.info("Kyora keyboard: shown (\(reason, privacy: .public))")
        }
    }

    /// Hide; with `resign`, the field gives up its focus too.
    func hide(resign: Bool) {
        editor.endComposition()
        if visible {
            visible = false
            InputDiagnostics.shared.note("Kyora keyboard hidden")
        }
        if resign {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
    }

    // MARK: Keys

    func press(_ key: Character) {
        edit { text in editor.type(key, into: &text) }
        if shifted && layout != .symbols { shifted = false }
    }

    func space() { press(" ") }

    func backspace() {
        edit { text in editor.backspace(&text) }
    }

    func paste() {
        guard let pasted = UIPasteboard.general.string, !pasted.isEmpty else { return }
        edit { text in editor.insert(pasted, into: &text) }
    }

    func submit() {
        guard let target else { return }
        lastKeyPress = Date()
        editor.endComposition()
        let text: String = target.text.wrappedValue
        Log.agent.info("Kyora keyboard: send (\(text.count, privacy: .public) characters) for \(target.id, privacy: .public)")
        InputDiagnostics.shared.note("Kyora keyboard: send (\(text.count) characters)")
        target.submit(text)
    }

    func toggleShift() { shifted.toggle() }

    /// Korean letters showing, or symbols over Korean letters. (A switch: comparing enums with
    /// `==` and dot-members is slow to type-check under Swift Playground's memory limit.)
    private static func isKorean(_ layout: KeyboardLayouts.Layout, letters: KeyboardLayouts.Layout) -> Bool {
        switch layout {
        case .korean:
            return true
        case .symbols:
            if case .korean = letters { return true }
            return false
        default:
            return false
        }
    }

    /// 한 ⇄ A
    func toggleLanguage() {
        editor.endComposition()
        let koreanNow: Bool = Self.isKorean(layout, letters: letters)
        let next: KeyboardLayouts.Layout = koreanNow ? .english : .korean
        setLayout(next)
    }

    /// 123 ⇄ letters
    func toggleSymbols() {
        editor.endComposition()
        setLayout(layout == .symbols ? letters : .symbols)
    }

    func setLayout(_ next: KeyboardLayouts.Layout) {
        layout = next
        shifted = false
        if next != .symbols {
            letters = next
            UserDefaults.standard.set(next.rawValue, forKey: Self.layoutKey)
        }
    }

    private func edit(_ change: (inout String) -> Void) {
        guard let target else { return }
        lastKeyPress = Date()
        var text: String = target.text.wrappedValue
        change(&text)
        target.text.wrappedValue = text
    }

    // MARK: Observation (written out instead of the @Observable macro, which made the
    // compiler expand every property: too slow for Swift Playground on the iPad)
    private let _observationRegistrar = ObservationRegistrar()
    nonisolated func access<Member>(keyPath: KeyPath<KeyboardRouter, Member>) {
        _observationRegistrar.access(self, keyPath: keyPath)
    }
    nonisolated func withMutation<Member, MutationResult>(keyPath: KeyPath<KeyboardRouter, Member>, _ mutation: () throws -> MutationResult) rethrows -> MutationResult {
        try _observationRegistrar.withMutation(of: self, keyPath: keyPath, mutation)
    }
}

extension KeyboardRouter: Observation.Observable {}

// MARK: - The keyboard

struct JarvisKeyboardView: View {
    @Environment(JarvisController.self) private var jarvis
    private var router: KeyboardRouter { KeyboardRouter.shared }
    private var ko: Bool { jarvis.currentLanguage == .korean }

    /// Height for a given width (keys are a little smaller on a narrow screen).
    static func height(width: CGFloat) -> CGFloat {
        let key: CGFloat = width < 520 ? 40 : 48
        return key * 4 + 6 * 3 + 30 + 16
    }

    private func keyHeight(_ width: CGFloat) -> CGFloat { width < 520 ? 40 : 48 }

    // Small named parts: Swift Playground type-checks each expression under a tight memory limit.
    var body: some View {
        GeometryReader { (geo: GeometryProxy) in
            keys(height: keyHeight(geo.size.width))
        }
        .background(panelFill)
        .overlay(panelEdge)
    }

    private var panelFill: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color(red: 0.02, green: 0.06, blue: 0.12).opacity(0.97))
    }

    private var panelEdge: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(Holo.cyan.opacity(0.45))
            .allowsHitTesting(false)
    }

    private func keys(height h: CGFloat) -> some View {
        VStack(spacing: 6) {
            topBar
            letterRow(0, height: h)
            letterRow(1, height: h)
            thirdRow(height: h)
            bottomRow(height: h)
        }
        .padding(8)
        .erased()
    }

    private func thirdRow(height h: CGFloat) -> some View {
        HStack(spacing: 6) {
            shiftKey(height: h)
            letterKeys(2, height: h)
            backspaceKey(height: h)
        }
        .erased()
    }

    private func backspaceKey(height h: CGFloat) -> some View {
        RepeatKey(height: h, action: { () -> Void in router.backspace() }) {
            Image(systemName: "delete.left").font(.system(size: 18, weight: .semibold))
        }
        .frame(width: h * 1.4)
        .keyFrame("backspace")
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "keyboard").foregroundStyle(Holo.cyan)
            Text(ko ? "쿄라 키보드" : "KYORA KEYBOARD")
                .font(Holo.mono(10, .bold))
                .foregroundStyle(Holo.cyan)
            Text(ko ? "· 시스템 키보드가 뜨지 않아 대신 표시합니다" : "· shown because the system keyboard did not appear")
                .font(Holo.mono(9))
                .foregroundStyle(Holo.ice.opacity(0.55))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            Button { router.hide(resign: true) } label: {
                Image(systemName: "keyboard.chevron.compact.down")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Holo.ice)
                    .frame(width: 44, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(ko ? "키보드 숨기기" : "Hide keyboard")
        }
        .frame(height: 30)
        .erased()
    }

    private func letterRow(_ index: Int, height: CGFloat) -> some View {
        HStack(spacing: 6) { letterKeys(index, height: height) }
    }

    private func letterKeys(_ index: Int, height: CGFloat) -> some View {
        let keys: [Character] = rowKeys(index)
        return ForEach(0..<keys.count, id: \.self) { (i: Int) in
            letterKey(keys[i], height: height)
        }
    }

    private func rowKeys(_ index: Int) -> [Character] {
        let rows: [[Character]] = KeyboardLayouts.rows(router.layout, shifted: router.shifted)
        return index < rows.count ? rows[index] : []
    }

    private func letterKey(_ key: Character, height: CGFloat) -> some View {
        KeyButton(height: height, action: { () -> Void in router.press(key) }) {
            Text(String(key)).font(.system(size: 19, weight: .medium, design: .rounded))
        }
        .keyFrame(String(key))
    }

    private func shiftKey(height: CGFloat) -> some View {
        let symbols: Bool = router.layout == .symbols
        let lit: Bool = router.shifted && !symbols
        return KeyButton(height: height, highlighted: lit, action: { () -> Void in router.toggleShift() }) {
            shiftLabel(symbols)
        }
        .frame(width: height * 1.4)
    }

    @ViewBuilder
    private func shiftLabel(_ symbols: Bool) -> some View {
        if symbols {
            Text(symbolsCaption).font(Holo.mono(13, .bold))
        } else {
            Image(systemName: router.shifted ? "shift.fill" : "shift").font(.system(size: 17, weight: .semibold))
        }
    }

    private var symbolsCaption: String { router.shifted ? "123" : "#+=" }

    private func bottomRow(height: CGFloat) -> some View {
        let symbols: Bool = router.layout == .symbols
        let languageLabel: String = router.layout == .korean ? "A" : "한"
        let sendLabel: String = ko ? "보내기" : "send"
        return HStack(spacing: 6) {
            KeyButton(height: height, action: { router.toggleSymbols() }) {
                Text(symbols ? (ko ? "가A" : "ABC") : "123").font(Holo.mono(13, .bold))
            }
            .frame(width: height * 1.5)
            KeyButton(height: height, action: { router.toggleLanguage() }) {
                HStack(spacing: 3) {
                    Image(systemName: "globe").font(.system(size: 14))
                    Text(languageLabel).font(.system(size: 15, weight: .semibold))
                }
            }
            .frame(width: height * 1.5)
            .keyFrame("language")
            KeyButton(height: height, action: { router.space() }) {
                Text(ko ? "간격" : "space").font(Holo.mono(13))
            }
            .keyFrame("space")
            KeyButton(height: height, action: { router.paste() }) {
                Image(systemName: "doc.on.clipboard").font(.system(size: 16))
            }
            .frame(width: height * 1.2)
            .accessibilityLabel(ko ? "붙여넣기" : "Paste")
            KeyButton(height: height, tint: Holo.cyan, action: { router.submit() }) {
                HStack(spacing: 4) {
                    Image(systemName: "return").font(.system(size: 15, weight: .bold))
                    Text(sendLabel).font(Holo.mono(13, .bold))
                }
            }
            .frame(width: height * 2.2)
            .keyFrame("send")
        }
        .erased()
    }
}

/// One key: reacts on touch-up like a button, never takes the keyboard focus.
private struct KeyButton<Label: View>: View {
    let height: CGFloat
    var highlighted = false
    var tint: Color = Color.white
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Button(action: action) {
            label
                .foregroundStyle(tint == Color.white ? Color.white : Holo.deep)
                .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
                .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(KeyStyle(highlighted: highlighted, tint: tint))
    }
}

private struct KeyStyle: ButtonStyle {
    let highlighted: Bool
    let tint: Color

    func makeBody(configuration: Configuration) -> some View {
        let pressed: Bool = configuration.isPressed
        let base: Color = tint == Color.white ? Color.white.opacity(highlighted ? 0.28 : 0.10) : tint.opacity(0.9)
        return configuration.label
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(pressed ? Holo.cyan.opacity(0.45) : base))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Holo.cyan.opacity(0.28)).allowsHitTesting(false))
    }
}

/// Backspace: one press deletes one character; holding it keeps deleting.
private struct RepeatKey<Label: View>: View {
    let height: CGFloat
    let action: () -> Void
    @ViewBuilder let label: Label
    @State private var repeating: Task<Void, Never>?
    @State private var fired = false

    private var keyShape: RoundedRectangle { RoundedRectangle(cornerRadius: 8, style: .continuous) }
    private var keyFill: Color { repeating == nil ? Color.white.opacity(0.10) : Holo.cyan.opacity(0.45) }

    var body: some View {
        label
            .foregroundStyle(Color.white)
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
            .background(keyShape.fill(keyFill))
            .overlay(keyShape.strokeBorder(Holo.cyan.opacity(0.28)).allowsHitTesting(false))
            .contentShape(Rectangle())
            .gesture(press)
            .accessibilityLabel("Delete")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { () -> Void in action() }
    }

    private var press: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { (_: DragGesture.Value) -> Void in start() }
            .onEnded { (_: DragGesture.Value) -> Void in stop() }
    }

    private func start() {
        guard repeating == nil else { return }
        fired = false
        repeating = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            while !Task.isCancelled {
                fired = true
                action()
                try? await Task.sleep(nanoseconds: 80_000_000)
            }
        }
    }

    private func stop() {
        repeating?.cancel()
        repeating = nil
        if !fired { action() }
        fired = false
    }
}

private extension View {
    /// Records where a key is (for the CI touch test; cheap otherwise).
    func keyFrame(_ name: String) -> some View {
        onGeometryChange(for: CGRect.self) { proxy in proxy.frame(in: .global) } action: { frame in
            KeyboardRouter.shared.keyFrames[name] = frame
        }
    }
}

// MARK: - SwiftUI text fields

struct JarvisKeyboardField: ViewModifier {
    let id: String
    let text: Binding<String>
    let focused: FocusState<Bool>.Binding
    let submit: (String) -> Void

    func body(content: Content) -> some View {
        content
            .focused(focused)
            .onChange(of: focused.wrappedValue) { _, on in
                if on {
                    KeyboardRouter.shared.focus(KeyboardTarget(id: id, text: text, submit: submit))
                } else {
                    KeyboardRouter.shared.blur(id)
                }
            }
            .onDisappear { KeyboardRouter.shared.detach(id) }
    }
}

extension View {
    /// Lets Kyora's own keyboard type into this text field when the system keyboard does not appear.
    func jarvisKeyboard(id: String, text: Binding<String>, focused: FocusState<Bool>.Binding, submit: @escaping (String) -> Void) -> some View {
        modifier(JarvisKeyboardField(id: id, text: text, focused: focused, submit: submit))
    }
}
