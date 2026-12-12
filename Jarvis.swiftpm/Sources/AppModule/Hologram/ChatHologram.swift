import KyoraCore
import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers

/// Text + voice chat hologram: conversation, live transcript, input field,
/// user-microphone and AI-voice mute toggles, and the 3D-space button.
/// Present on every screen of the app (requirement 16).
struct ChatHologram: View {
    @Environment(JarvisController.self) private var jarvis
    @State private var draft = ""
    @State private var focused = false
    @State private var pickingFiles = false
    @State private var pickingPhotos = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var dropTargeted = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    var compact = false

    // The body is built from small named parts: Swift Playground's type checker has a memory
    // limit per expression, and one long body went past it.
    var body: some View {
        withInputs(framedChat)
    }

    private var framedChat: some View {
        let edge: Color = Holo.green.opacity(dropTargeted ? 0.9 : 0)
        let frame: RoundedRectangle = RoundedRectangle(cornerRadius: 14)
        return chatStack
            .padding(12)
            .holoPanel()
            .overlay(frame.strokeBorder(edge, lineWidth: 2).allowsHitTesting(false))
            .erased()
    }

    private var chatStack: some View {
        VStack(spacing: 8) {
            if !compact { messageList }
            // Live transcript and status in their own small views, so frequent updates from the
            // recogniser don't re-render the whole chat (and the text field) each time.
            PartialTranscriptRow()
            if jarvis.pendingConfirmation != nil { confirmationBar }
            InputStatusLine()
            if !jarvis.attachments.isEmpty { AttachmentChips() }
            inputBar
        }
    }

    private var messageList: some View {
        ScrollViewReader { (proxy: ScrollViewProxy) in
            ScrollView {
                messageRows.padding(.vertical, 4)
            }
            .frame(maxHeight: 220)
            .onChange(of: jarvis.messages.last?.text) { _, _ in scrollToEnd(proxy) }
        }
        .erased()
    }

    private var messageRows: some View {
        LazyVStack(alignment: .leading, spacing: 8) {
            ForEach(jarvis.messages.suffix(40)) { (m: ChatMessage) in
                MessageBubble(message: m).id(m.id)
            }
        }
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        guard let id = jarvis.messages.last?.id else { return }
        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .bottom) }
    }

    /// Files dropped on the chat (Files, Photos, Safari… on iPad) are attached; the file and
    /// photo pickers.
    private func withInputs<Content: View>(_ content: Content) -> some View {
        content
            .onDrop(of: [UTType.item], isTargeted: $dropTargeted) { providers in droppedFiles(providers) }
            .fileImporter(isPresented: $pickingFiles, allowedContentTypes: [UTType.item], allowsMultipleSelection: true) { result in pickedFiles(result) }
            .photosPicker(isPresented: $pickingPhotos, selection: $photoItems, maxSelectionCount: 10, matching: .any(of: [.images, .videos]))
            .onChange(of: photoItems) { _, items in pickedPhotos(items) }
    }

    private func droppedFiles(_ providers: [NSItemProvider]) -> Bool {
        AttachmentDrop.load(providers) { urls in jarvis.attach(urls: urls) }
        return true
    }

    private func pickedFiles(_ result: Result<[URL], any Error>) {
        if case .success(let urls) = result { jarvis.attach(urls: urls) }
    }

    private func pickedPhotos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        photoItems = []
        Task { await AttachmentDrop.loadPhotos(items) { urls in jarvis.attach(urls: urls) } }
    }

    /// Attach files, photos, the pasteboard or the camera's view; camera vision; screen sharing.
    private var plusMenu: some View {
        let ko: Bool = jarvis.currentLanguage == .korean
        let hint: String = ko ? "첨부와 비전" : "Attachments and vision"
        return Menu {
            attachItems(ko)
            Divider()
            cameraItem(ko)
            sharingItem(ko)
            if sizeClass == .compact {
                Divider()
                phoneItems(ko)
            }
        } label: {
            plusLabel(ko)
        }
        .accessibilityLabel(hint)
        .erased()
    }

    private func menuButton(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
        }
    }

    @ViewBuilder
    private func attachItems(_ ko: Bool) -> some View {
        menuButton(ko ? "파일 첨부" : "Attach files", "doc.badge.plus", pickFiles)
        menuButton(ko ? "사진·동영상 첨부" : "Attach photos or videos", "photo.on.rectangle", pickPhotos)
        menuButton(ko ? "붙여넣기" : "Paste", "doc.on.clipboard", pasteIn)
        menuButton(ko ? "카메라 화면 첨부" : "Attach what the camera sees", "camera", attachCamera)
    }

    private func cameraItem(_ ko: Bool) -> some View {
        let on: Bool = jarvis.vision.isOn
        let command: String = on ? (ko ? "카메라 꺼" : "turn off the camera") : (ko ? "카메라 켜" : "turn on the camera")
        let title: String = on ? (ko ? "카메라 끄기" : "Turn the camera off") : (ko ? "실시간 카메라 비전" : "Live camera vision")
        let icon: String = on ? "eye.slash" : "eye"
        return menuButton(title, icon) { () -> Void in
            jarvis.submit(command, modality: .button)
        }
    }

    private func sharingItem(_ ko: Bool) -> some View {
        let on: Bool = jarvis.screenShare.isSharing
        let command: String = on ? (ko ? "화면 공유 중지" : "stop sharing") : (ko ? "화면 공유해줘" : "share my screen")
        let title: String = on ? (ko ? "화면 공유 중지" : "Stop screen sharing") : (ko ? "화면 공유" : "Share screen")
        let icon: String = on ? "rectangle.slash" : "rectangle.on.rectangle"
        return menuButton(title, icon) { () -> Void in
            jarvis.submit(command, modality: .button)
        }
    }

    /// On a phone the 3D and studio buttons live in the + menu.
    @ViewBuilder
    private func phoneItems(_ ko: Bool) -> some View {
        menuButton(spaceTitle(ko), "cube.transparent", toggleSpace)
        menuButton(ko ? "스튜디오" : "Studio", "hammer.fill", toggleStudio)
        menuButton(ko ? "영상 스튜디오" : "Video studio", "film", toggleVideo)
    }

    private func spaceTitle(_ ko: Bool) -> String {
        if jarvis.spaceOpen { return ko ? "3D 공간 닫기" : "Close the 3D space" }
        return ko ? "3D 공간" : "3D space"
    }

    private func plusLabel(_ ko: Bool) -> some View {
        let lit: Bool = jarvis.vision.isOn || jarvis.screenShare.isSharing || !jarvis.attachments.isEmpty
        let tint: Color = lit ? Holo.green : Holo.cyan
        let caption: String = ko ? "첨부" : "ADD"
        let shape: RoundedRectangle = RoundedRectangle(cornerRadius: 9)
        let back: Color = Color.white.opacity(0.03)
        let edge: Color = Holo.cyan.opacity(0.3)
        return plusIcon(caption)
            .foregroundStyle(tint)
            .frame(width: 44, height: 42)
            .background(shape.fill(back))
            .overlay(shape.strokeBorder(edge).allowsHitTesting(false))
    }

    private func plusIcon(_ caption: String) -> some View {
        VStack(spacing: 2) {
            Image(systemName: "plus.circle.fill").font(.system(size: 19, weight: .semibold))
            Text(caption).font(Holo.mono(7, .bold))
        }
    }

    private func pickFiles() { pickingFiles = true }

    private func pickPhotos() { pickingPhotos = true }

    private func pasteIn() { AttachmentDrop.paste(into: jarvis, draft: $draft) }

    private func attachCamera() {
        let controller: JarvisController = jarvis
        Task { @MainActor in
            await controller.attachCameraPhoto()
        }
    }

    private func toggleSpace() { jarvis.setSpaceOpen(!jarvis.spaceOpen) }

    private func toggleStudio() { jarvis.togglePanel(.studio) }

    private func toggleVideo() { jarvis.togglePanel(.video) }

    /// Two rows, so the text field always has room: the field with send and TALK on top, the
    /// toggles below (folded away while typing). In one row with every button, a narrow window
    /// (the Swift Playground preview pane, Split View, a phone) squeezed the field to nothing.
    private var inputBar: some View {
        VStack(spacing: 8) {
            inputRow
            if !jarvis.typing { toggleRow }
        }
    }

    private var inputRow: some View {
        HStack(spacing: 8) {
            plusMenu
            inputField
            keyboardButton
            sendButton
            TalkButton()
        }
    }

    private var toggleRow: some View {
        HStack(spacing: 8) {
            micToggle
            voiceToggle
            Spacer(minLength: 0)
            // On a phone the 3D and studio buttons live in the + menu.
            if sizeClass != .compact { panelToggles }
        }
        .erased()
    }

    @ViewBuilder
    private var panelToggles: some View {
        HoloIconToggle(icon: "cube.transparent", active: jarvis.spaceOpen, tint: Holo.amber, label: "3D", action: toggleSpace)
        HoloIconToggle(icon: "hammer.fill", active: jarvis.isPanelOpen(.studio), tint: Holo.green, label: "STUDIO", action: toggleStudio)
        HoloIconToggle(icon: "film", active: jarvis.isPanelOpen(.video), tint: Holo.cyan, label: "VIDEO", action: toggleVideo)
    }

    private var micToggle: some View {
        let muted: Bool = jarvis.micMuted
        return HoloIconToggle(icon: muted ? "mic.slash.fill" : "mic.fill", active: !muted,
                              tint: muted ? Holo.red : Holo.cyan, label: muted ? "MIC OFF" : "MIC") {
            jarvis.setMicMuted(!muted)
        }
    }

    private var voiceToggle: some View {
        let muted: Bool = jarvis.voiceMuted
        return HoloIconToggle(icon: muted ? "speaker.slash.fill" : "speaker.wave.2.fill", active: !muted,
                              tint: muted ? Holo.red : Holo.cyan, label: muted ? "AI MUTED" : "VOICE") {
            jarvis.setVoiceMuted(!muted)
        }
    }

    private var placeholder: String {
        jarvis.currentLanguage == .korean ? "쿄라에게 말하거나 입력하십시오…" : "Speak or type to Kyora…"
    }

    private var inputField: some View {
        fieldBox
            .onTapGesture { () -> Void in
                focused = true
            }
            .onChange(of: focused) { (_: Bool, on: Bool) -> Void in
                focusChanged(on)
            }
            .onChange(of: KeyboardRouter.shared.visible) { (_: Bool, _: Bool) -> Void in
                updateTyping()
            }
            .onChange(of: draft) { (_: String, text: String) -> Void in
                draftChanged(text)
            }
            .erased()
            .layoutPriority(1)
    }

    private var fieldBox: some View {
        let border: Color = Holo.cyan.opacity(focused ? 0.8 : 0.3)
        let shape: RoundedRectangle = RoundedRectangle(cornerRadius: 10)
        return textField
            .frame(height: JarvisTextField.lineHeight)
            .frame(minWidth: 96, maxWidth: .infinity)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(shape.fill(Color.black.opacity(0.35)))
            // Decoration only: it must never take the taps meant for the text field.
            .overlay(shape.strokeBorder(border).allowsHitTesting(false))
            .contentShape(shape)
    }

    /// A UIKit text field: Return (software or hardware keyboard) sends exactly what is in it.
    private var textField: JarvisTextField {
        JarvisTextField(text: $draft, focused: $focused, placeholder: placeholder) { (text: String) -> Void in
            send(text)
        }
    }

    private func focusChanged(_ on: Bool) {
        // Kyora's own keyboard follows the field (it appears if the system keyboard does not).
        if on { KeyboardRouter.shared.focus(chatTarget) } else { KeyboardRouter.shared.blur("chat") }
        updateTyping()
    }

    private func draftChanged(_ text: String) {
        let hasText: Bool = !text.trimmingCharacters(in: .whitespaces).isEmpty
        jarvis.noteTyping(hasText: hasText)
    }

    /// What Kyora's own keyboard types into, and what its send key does.
    private var chatTarget: KeyboardTarget {
        KeyboardTarget(id: "chat", text: $draft, submit: { text in send(text) })
    }

    /// Typing (the HUD makes room): the field has focus, or Kyora's keyboard types into it.
    private func updateTyping() {
        let router = KeyboardRouter.shared
        jarvis.setTyping(focused || (router.visible && router.targetID == "chat"))
    }

    /// ⌨︎: Kyora's own keyboard on or off (it also comes up by itself when the system one does not).
    private var keyboardButton: some View {
        let router = KeyboardRouter.shared
        let on: Bool = router.visible && router.targetID == "chat"
        return Button {
            focused = true
            router.toggle(for: chatTarget)
        } label: {
            Image(systemName: on ? "keyboard.fill" : "keyboard")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(on ? Holo.cyan : Holo.ice.opacity(0.75))
                .frame(width: 34, height: 42)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(jarvis.currentLanguage == .korean ? "쿄라 키보드" : "Kyora keyboard")
        .erased()
    }

    private var sendButton: some View {
        let empty: Bool = draft.isEmpty && jarvis.attachments.isEmpty
        let blank: Bool = draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && jarvis.attachments.isEmpty
        let tint: Color = empty ? Holo.ice.opacity(0.3) : Holo.cyan
        let glow: Color = empty ? Color.clear : Holo.cyan
        return Button { send(draft) } label: {
            Image(systemName: "arrow.up.circle.fill")
                .font(.system(size: 30))
                .foregroundStyle(tint)
                .holoGlow(glow, radius: 6)
        }
        .buttonStyle(.plain)
        .disabled(blank)
        .keyboardShortcut(.return, modifiers: .command)
        .erased()
    }

    /// Send what was typed (the field's own text, so a binding update still in flight cannot
    /// lose it). The keyboard stays up for the next message.
    private func send(_ typed: String) {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !jarvis.attachments.isEmpty else { return }
        draft = ""
        jarvis.submit(text, modality: .text)
    }

    /// Yes / No buttons while Kyora waits for a confirmation ("Shall I call …?").
    private var confirmationBar: some View {
        let ko: Bool = jarvis.currentLanguage == .korean
        return HStack(spacing: 10) {
            Image(systemName: "questionmark.circle.fill").foregroundStyle(Holo.amber)
            Text(ko ? "진행할까요?" : "Proceed?")
                .font(Holo.mono(12))
                .foregroundStyle(Holo.ice.opacity(0.9))
            Spacer(minLength: 0)
            Button(ko ? "네" : "Yes") { jarvis.answerConfirmation(true) }
                .buttonStyle(.borderedProminent)
                .tint(Holo.cyan)
            Button(ko ? "아니요" : "No") { jarvis.answerConfirmation(false) }
                .buttonStyle(.bordered)
                .tint(Holo.red)
        }
        .padding(.horizontal, 4)
        .erased()
        .transition(.opacity)
    }
}

struct HoloIconToggle: View {
    let icon: String
    let active: Bool
    var tint: Color = Holo.cyan
    var label: String = ""
    let action: () -> Void

    var body: some View {
        Button(action: tapped) {
            face
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityLabel(label)
    }

    private func tapped() {
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        action()
    }

    private var face: some View {
        let fg: Color = active ? tint : Holo.ice.opacity(0.7)
        let fill: Color = active ? tint.opacity(0.16) : Color.white.opacity(0.03)
        let edge: Color = tint.opacity(active ? 0.85 : 0.3)
        let glow: Color = active ? tint : Color.clear
        let shape: RoundedRectangle = RoundedRectangle(cornerRadius: 9)
        return VStack(spacing: 2) {
            Image(systemName: icon).font(.system(size: 17, weight: .semibold))
            if !label.isEmpty { Text(label).font(Holo.mono(7, .bold)) }
        }
        .foregroundStyle(fg)
        .frame(width: 50, height: 42)
        .background(shape.fill(fill))
        .overlay(shape.strokeBorder(edge))
        .holoGlow(glow, radius: 4)
    }
}

struct MessageBubble: View {
    let message: ChatMessage

    private func linkButton(_ link: ChatLink) -> some View {
        Link(destination: link.url) {
            Label(link.title, systemImage: "arrow.up.forward.app")
                .font(Holo.mono(11, .bold))
                .foregroundStyle(Holo.deep)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(Holo.cyan))
        }
    }
    private var isUser: Bool { message.role == .user }
    private var tint: Color { isUser ? Holo.amber : Holo.cyan }
    private var header: String { (isUser ? "YOU · " : "KYORA · ") + message.language.rawValue }
    private var shownText: String { message.text.isEmpty && message.isStreaming ? "…" : message.text }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if isUser { Spacer(minLength: 40) }
            content
            if !isUser { Spacer(minLength: 40) }
        }
    }

    private var content: some View {
        VStack(alignment: isUser ? .trailing : .leading, spacing: 3) {
            HUDLabel(text: header, color: tint, size: 8)
            bubbleText
            if !message.attachmentNames.isEmpty { attachmentRow }
            if let link = message.link { linkButton(link) }
        }
    }

    private var bubbleText: some View {
        let shape: RoundedRectangle = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let fill: Color = tint.opacity(0.10)
        let edge: Color = tint.opacity(0.35)
        return Text(shownText)
            .font(.system(size: 14, weight: .regular, design: .rounded))
            .foregroundStyle(Color.white.opacity(0.95))
            .textSelection(.enabled)
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background(shape.fill(fill))
            .overlay(shape.strokeBorder(edge))
    }

    private var attachmentRow: some View {
        HStack(spacing: 4) {
            ForEach(Array(message.attachmentNames.prefix(6)), id: \.self) { (name: String) in
                attachmentChip(name)
            }
        }
    }

    private func attachmentChip(_ name: String) -> some View {
        Label(name, systemImage: "paperclip")
            .font(Holo.mono(9))
            .lineLimit(1)
            .foregroundStyle(Holo.amber)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(Capsule().fill(Holo.amber.opacity(0.12)))
    }
}


/// The words being recognised right now.
struct PartialTranscriptRow: View {
    @Environment(JarvisController.self) private var jarvis

    var body: some View {
        let text: String = jarvis.partialTranscript
        if !text.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: "waveform").foregroundStyle(Holo.cyan)
                Text(text)
                    .font(Holo.mono(12))
                    .foregroundStyle(Holo.ice.opacity(0.8))
                    .lineLimit(2)
                Spacer()
            }
            .transition(.opacity)
        }
    }
}

/// One line saying what the input side is doing: working on a request, listening, asleep,
/// typing, or a microphone problem with a way to fix it.
struct InputStatusLine: View {
    @Environment(JarvisController.self) private var jarvis

    private struct Status {
        var icon: String
        var text: String
        var color: Color
        var fixSettings = false
    }

    private var status: Status {
        let ko: Bool = jarvis.currentLanguage == .korean
        if jarvis.busy {
            return Status(icon: "hourglass", text: ko ? "요청을 처리하고 있습니다…" : "Working on it…", color: Holo.amber)
        }
        if jarvis.pushToTalkActive {
            return Status(icon: "mic.fill", text: ko ? "듣고 있습니다 — 말씀이 끝나면 버튼에서 손을 떼십시오" : "Listening — let go when you're done", color: Holo.green)
        }
        if jarvis.micMuted {
            return Status(icon: "mic.slash", text: ko ? "마이크가 꺼져 있습니다 — MIC 또는 말하기 버튼을 한 번 누르면 켜집니다" : "Microphone off — tap MIC or TALK once to turn it on", color: Holo.ice.opacity(0.6))
        }
        switch jarvis.voiceState {
        case .denied:
            return Status(icon: "exclamationmark.triangle.fill",
                          text: ko ? "마이크·음성 인식 권한이 꺼져 있습니다" : "Microphone or speech permission is off", color: Holo.red, fixSettings: true)
        case .failed(let why):
            return Status(icon: "exclamationmark.triangle.fill", text: (ko ? "음성 인식 문제: " : "Voice problem: ") + why, color: Holo.red)
        case .starting:
            return Status(icon: "mic", text: ko ? "마이크를 켜는 중…" : "Starting the microphone…", color: Holo.ice.opacity(0.7))
        case .off:
            return Status(icon: "mic", text: ko ? "듣기를 켜는 중입니다 — 바로 켜려면 말하기 버튼을 한 번 누르십시오" : "Turning listening on — tap TALK once to start now", color: Holo.ice.opacity(0.7))
        case .listening:
            break
        }
        if jarvis.composing {
            return Status(icon: "keyboard", text: ko ? "입력 중 — \"쿄라\"로 부르는 말만 음성으로 받습니다" : "Typing — speech only counts when it starts with \"Kyora\"", color: Holo.ice.opacity(0.6))
        }
        if !jarvis.isAwake {
            return Status(icon: "moon.zzz", text: ko ? "대기 중 — \"Wake up Kyora\" 또는 \"쿄라, …\"라고 말씀하십시오" : "Asleep — say \"Wake up Kyora\" or \"Kyora, …\"", color: Holo.ice.opacity(0.6))
        }
        if let ignored = jarvis.recentlyIgnored {
            let why: String = InputStatusLine.reason(ignored.reason, korean: ko)
            return Status(icon: "ear", text: (ko ? "무시한 말 (" + why + "): " : "Ignored (" + why + "): ") + ignored.text,
                          color: Holo.amber.opacity(0.85))
        }
        if !jarvis.lastHeard.isEmpty {
            return Status(icon: "ear", text: (ko ? "들은 말: " : "Heard: ") + jarvis.lastHeard, color: Holo.cyan.opacity(0.8))
        }
        return Status(icon: "waveform", text: ko ? "듣고 있습니다 — 그냥 말씀하시면 됩니다" : "Listening — just talk", color: Holo.cyan.opacity(0.8))
    }

    /// Why heard speech was set aside, in a few words.
    static func reason(_ code: String, korean ko: Bool) -> String {
        switch code {
        case "echo": return ko ? "제 목소리" : "my own voice"
        case "while speaking": return ko ? "제가 말하는 중" : "while I spoke"
        case "speech tail": return ko ? "제 말 끝부분" : "end of my sentence"
        case "typing": return ko ? "입력 중" : "you were typing"
        case "duplicate": return ko ? "반복" : "repeated"
        case "unclear": return ko ? "불분명" : "unclear"
        case "music": return ko ? "음악 재생 중" : "music playing"
        case "filler": return ko ? "추임새" : "filler"
        case "someone else": return ko ? "다른 분께 하신 말" : "for someone else"
        default: return code
        }
    }

    var body: some View {
        let st: Status = status
        return HStack(spacing: 6) {
            statusTap(st)
            if st.fixSettings { settingsLink }
            // Set aside as someone else's but meant for Kyora: one tap carries it out (and teaches Kyora).
            if jarvis.recentlyIgnored?.reason == "someone else" { claimButton }
        }
        .foregroundStyle(st.color)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }

    /// Tap: the input check (microphone, recogniser, keyboard and text field, right now).
    private func statusTap(_ st: Status) -> some View {
        HStack(spacing: 6) {
            Image(systemName: st.icon).font(.system(size: 11, weight: .semibold))
            Text(st.text).font(Holo.mono(11)).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 4)
            Image(systemName: "stethoscope").font(.system(size: 11, weight: .semibold)).opacity(0.7)
        }
        .contentShape(Rectangle())
        .onTapGesture { () -> Void in
            jarvis.showInputCheck = true
        }
        .onGeometryChange(for: CGRect.self) { (proxy: GeometryProxy) -> CGRect in
            proxy.frame(in: .global)
        } action: { (frame: CGRect) -> Void in
            InputDiagnostics.shared.statusFrame = frame
        }
        .erased()
    }

    @ViewBuilder
    private var settingsLink: some View {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            Link(settingsTitle, destination: url)
                .font(Holo.mono(11, .bold))
        }
    }

    private var settingsTitle: String {
        jarvis.currentLanguage == .korean ? "설정 열기" : "Open Settings"
    }

    private var claimButton: some View {
        let label: String = jarvis.currentLanguage == .korean ? "제게 하신 말" : "That was for you"
        return Button(label) { () -> Void in
            jarvis.claimIgnoredSpeech()
        }
        .font(Holo.mono(11, .bold))
        .accessibilityIdentifier("claim-ignored")
    }
}

/// TALK: one tap and Kyora listens — just speak, no need to hold anything (the end of the sentence
/// is found automatically). Holding it still works as push-to-talk for noisy rooms: Kyora listens
/// while it is held and carries out what was said on release.
struct TalkButton: View {
    @Environment(JarvisController.self) private var jarvis
    @State private var pressedAt: Date?
    @State private var holding = false
    @State private var holdTimer: Task<Void, Never>?

    var body: some View {
        let ko: Bool = jarvis.currentLanguage == .korean
        let hint: String = ko ? "누르면 듣기 시작 · 길게 누르면 누르는 동안 듣기" : "Tap to listen · hold to talk while held"
        return face
            .contentShape(Rectangle())
            .gesture(pressGesture)
            .accessibilityLabel(hint)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { () -> Void in
                jarvis.listenNow()
            }
            .onGeometryChange(for: CGRect.self) { (proxy: GeometryProxy) -> CGRect in
                proxy.frame(in: .global)
            } action: { (frame: CGRect) -> Void in
                InputDiagnostics.shared.talkFrame = frame
            }
    }

    /// Listening right now (held, or hands-free listening while awake).
    private var live: Bool {
        if jarvis.pushToTalkActive { return true }
        return jarvis.voiceState == .listening && jarvis.isAwake && !jarvis.micMuted
    }

    private var face: some View {
        let ko: Bool = jarvis.currentLanguage == .korean
        let on: Bool = live
        let tint: Color = on ? Holo.green : Holo.cyan
        let fill: Color = tint.opacity(on ? 0.22 : 0.08)
        let edge: Color = tint.opacity(0.5)
        let icon: String = jarvis.pushToTalkActive ? "mic.circle.fill" : (on ? "waveform.circle.fill" : "mic.circle")
        let label: String = on ? (ko ? "듣는 중" : "LIVE") : (ko ? "말하기" : "TALK")
        let shape: RoundedRectangle = RoundedRectangle(cornerRadius: 10)
        return VStack(spacing: 2) {
            Image(systemName: icon)
                .font(.system(size: 24, weight: .semibold))
            Text(label)
                .font(Holo.mono(8, .bold))
        }
        .foregroundStyle(tint)
        .frame(width: 52, height: 44)
        .background(shape.fill(fill))
        .overlay(shape.strokeBorder(edge))
        .erased()
    }

    private var pressGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { (_: DragGesture.Value) -> Void in
                pressBegan()
            }
            .onEnded { (_: DragGesture.Value) -> Void in
                pressEnded()
            }
    }

    private func pressBegan() {
        guard pressedAt == nil else { return }
        pressedAt = Date()
        holdTimer?.cancel()
        holdTimer = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled, pressedAt != nil else { return }
            holding = true
            jarvis.pushToTalk(true)
        }
    }

    private func pressEnded() {
        holdTimer?.cancel()
        holdTimer = nil
        if holding {
            jarvis.pushToTalk(false)
        } else {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            jarvis.listenNow()
        }
        holding = false
        pressedAt = nil
    }
}
