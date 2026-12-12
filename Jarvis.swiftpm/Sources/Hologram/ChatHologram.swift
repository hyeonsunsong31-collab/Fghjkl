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
        let cameraOn: Bool = jarvis.vision.isOn
        let sharing: Bool = jarvis.screenShare.isSharing
        return Menu {
            Button { pickingFiles = true } label: { Label(ko ? "파일 첨부" : "Attach files", systemImage: "doc.badge.plus") }
            Button { pickingPhotos = true } label: { Label(ko ? "사진·동영상 첨부" : "Attach photos or videos", systemImage: "photo.on.rectangle") }
            Button { AttachmentDrop.paste(into: jarvis, draft: $draft) } label: { Label(ko ? "붙여넣기" : "Paste", systemImage: "doc.on.clipboard") }
            Button { Task { await jarvis.attachCameraPhoto() } } label: { Label(ko ? "카메라 화면 첨부" : "Attach what the camera sees", systemImage: "camera") }
            Divider()
            Button {
                jarvis.submit(cameraOn ? (ko ? "카메라 꺼" : "turn off the camera") : (ko ? "카메라 켜" : "turn on the camera"), modality: .button)
            } label: {
                Label(cameraOn ? (ko ? "카메라 끄기" : "Turn the camera off") : (ko ? "실시간 카메라 비전" : "Live camera vision"),
                      systemImage: cameraOn ? "eye.slash" : "eye")
            }
            Button {
                jarvis.submit(sharing ? (ko ? "화면 공유 중지" : "stop sharing") : (ko ? "화면 공유해줘" : "share my screen"), modality: .button)
            } label: {
                Label(sharing ? (ko ? "화면 공유 중지" : "Stop screen sharing") : (ko ? "화면 공유" : "Share screen"),
                      systemImage: sharing ? "rectangle.slash" : "rectangle.on.rectangle")
            }
            if sizeClass == .compact {
                Divider()
                Button { jarvis.setSpaceOpen(!jarvis.spaceOpen) } label: {
                    Label(jarvis.spaceOpen ? (ko ? "3D 공간 닫기" : "Close the 3D space") : (ko ? "3D 공간" : "3D space"), systemImage: "cube.transparent")
                }
                Button { jarvis.showPanel(jarvis.activePanel == .studio ? nil : .studio) } label: {
                    Label(ko ? "스튜디오" : "Studio", systemImage: "hammer.fill")
                }
                Button { jarvis.showPanel(jarvis.activePanel == .video ? nil : .video) } label: {
                    Label(ko ? "영상 스튜디오" : "Video studio", systemImage: "film")
                }
            }
        } label: {
            VStack(spacing: 2) {
                Image(systemName: "plus.circle.fill").font(.system(size: 19, weight: .semibold))
                Text(ko ? "첨부" : "ADD").font(Holo.mono(7, .bold))
            }
            .foregroundStyle(cameraOn || sharing || !jarvis.attachments.isEmpty ? Holo.green : Holo.cyan)
            .frame(width: 44, height: 42)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.03)))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Holo.cyan.opacity(0.3)).allowsHitTesting(false))
        }
        .accessibilityLabel(ko ? "첨부와 비전" : "Attachments and vision")
    }

    /// Two rows, so the text field always has room: the field with send and TALK on top, the
    /// toggles below (folded away while typing). In one row with every button, a narrow window
    /// (the Swift Playground preview pane, Split View, a phone) squeezed the field to nothing.
    private var inputBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                plusMenu
                inputField
                keyboardButton
                sendButton
                TalkButton()
            }
            if !jarvis.typing {
                HStack(spacing: 8) {
                    micToggle
                    voiceToggle
                    Spacer(minLength: 0)
                    // On a phone the 3D and studio buttons live in the + menu.
                    if sizeClass != .compact {
                        HoloIconToggle(icon: "cube.transparent", active: jarvis.spaceOpen, tint: Holo.amber, label: "3D") {
                            jarvis.setSpaceOpen(!jarvis.spaceOpen)
                        }
                        HoloIconToggle(icon: "hammer.fill", active: jarvis.activePanel == .studio, tint: Holo.green, label: "STUDIO") {
                            jarvis.showPanel(jarvis.activePanel == .studio ? nil : .studio)
                        }
                        HoloIconToggle(icon: "film", active: jarvis.activePanel == .video, tint: Holo.cyan, label: "VIDEO") {
                            jarvis.showPanel(jarvis.activePanel == .video ? nil : .video)
                        }
                    }
                }
            }
        }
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
        let border: Color = Holo.cyan.opacity(focused ? 0.8 : 0.3)
        // A UIKit text field: Return (software or hardware keyboard) sends exactly what is in it.
        return JarvisTextField(text: $draft, focused: $focused, placeholder: placeholder) { text in send(text) }
            .frame(height: JarvisTextField.lineHeight)
            .frame(minWidth: 96, maxWidth: .infinity)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.35)))
            // Decoration only: it must never take the taps meant for the text field.
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(border).allowsHitTesting(false))
            .contentShape(RoundedRectangle(cornerRadius: 10))
            .onTapGesture { focused = true }
            .onChange(of: focused) { _, on in
                // Kyora's own keyboard follows the field (it appears if the system keyboard does not).
                if on { KeyboardRouter.shared.focus(chatTarget) } else { KeyboardRouter.shared.blur("chat") }
                updateTyping()
            }
            .onChange(of: KeyboardRouter.shared.visible) { _, _ in updateTyping() }
            .onChange(of: draft) { _, text in jarvis.noteTyping(hasText: !text.trimmingCharacters(in: .whitespaces).isEmpty) }
            .layoutPriority(1)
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
        Button(action: {
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            action()
        }) {
            VStack(spacing: 2) {
                Image(systemName: icon).font(.system(size: 17, weight: .semibold))
                if !label.isEmpty { Text(label).font(Holo.mono(7, .bold)) }
            }
            .foregroundStyle(active ? tint : Holo.ice.opacity(0.7))
            .frame(width: 50, height: 42)
            .background(RoundedRectangle(cornerRadius: 9).fill(active ? tint.opacity(0.16) : Color.white.opacity(0.03)))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(tint.opacity(active ? 0.85 : 0.3)))
            .holoGlow(active ? tint : .clear, radius: 4)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityLabel(label)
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
        let st = status
        HStack(spacing: 6) {
            // Tap: the input check (microphone, recogniser, keyboard and text field, right now).
            HStack(spacing: 6) {
                Image(systemName: st.icon).font(.system(size: 11, weight: .semibold))
                Text(st.text).font(Holo.mono(11)).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                Image(systemName: "stethoscope").font(.system(size: 11, weight: .semibold)).opacity(0.7)
            }
            .contentShape(Rectangle())
            .onTapGesture { jarvis.showInputCheck = true }
            .onGeometryChange(for: CGRect.self) { proxy in proxy.frame(in: .global) } action: { frame in
                InputDiagnostics.shared.statusFrame = frame
            }
            if st.fixSettings, let url = URL(string: UIApplication.openSettingsURLString) {
                let label: String = jarvis.currentLanguage == .korean ? "설정 열기" : "Open Settings"
                Link(label, destination: url)
                    .font(Holo.mono(11, .bold))
            }
            // Set aside as someone else's but meant for Kyora: one tap carries it out (and teaches Kyora).
            if jarvis.recentlyIgnored?.reason == "someone else" {
                let label: String = jarvis.currentLanguage == .korean ? "제게 하신 말" : "That was for you"
                Button(label) { jarvis.claimIgnoredSpeech() }
                    .font(Holo.mono(11, .bold))
                    .accessibilityIdentifier("claim-ignored")
            }
        }
        .foregroundStyle(st.color)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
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
        let live: Bool = jarvis.pushToTalkActive || (jarvis.voiceState == .listening && jarvis.isAwake && !jarvis.micMuted)
        let tint: Color = live ? Holo.green : Holo.cyan
        let fill: Color = tint.opacity(live ? 0.22 : 0.08)
        let edge: Color = tint.opacity(0.5)
        let icon: String = jarvis.pushToTalkActive ? "mic.circle.fill" : (live ? "waveform.circle.fill" : "mic.circle")
        let label: String = live ? (ko ? "듣는 중" : "LIVE") : (ko ? "말하기" : "TALK")
        VStack(spacing: 2) {
            Image(systemName: icon)
                .font(.system(size: 24, weight: .semibold))
            Text(label)
                .font(Holo.mono(8, .bold))
        }
        .foregroundStyle(tint)
        .frame(width: 52, height: 44)
        .background(RoundedRectangle(cornerRadius: 10).fill(fill))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(edge))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in pressBegan() }
                .onEnded { _ in pressEnded() }
        )
        .accessibilityLabel(ko ? "누르면 듣기 시작 · 길게 누르면 누르는 동안 듣기" : "Tap to listen · hold to talk while held")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { jarvis.listenNow() }
        .onGeometryChange(for: CGRect.self) { proxy in proxy.frame(in: .global) } action: { frame in
            InputDiagnostics.shared.talkFrame = frame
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
