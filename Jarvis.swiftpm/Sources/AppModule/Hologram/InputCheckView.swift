import KyoraCore
import SwiftUI
import AVFoundation
import Speech

/// The input check (tap the status line under the chat): what the keyboard, the text field, the
/// microphone and the recogniser are doing right now, with a second, plain text field to type
/// into and the latest input events. A screenshot of it shows where input stops.
struct InputCheckView: View {
    @Environment(JarvisController.self) private var jarvis
    @Environment(\.dismiss) private var dismiss
    @State private var testText = ""
    @FocusState private var testFocused: Bool
    @AppStorage(KeyboardRouter.modeKey) private var keyboardMode = "auto"
    @State private var copied = false
    @State private var reenabled: Set<String> = []
    private var ko: Bool { jarvis.currentLanguage == .korean }

    var body: some View {
        VStack(spacing: 0) {
            NavigationStack {
                List {
                    typeSection
                    statusSection
                    startupSection
                    actionSection
                    eventSection
                }
                .erased()
                .navigationTitle(ko ? "입력 점검" : "Input check")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(ko ? "닫기" : "Close") { dismiss() }
                    }
                }
            }
            // The main screen's Kyora keyboard is behind this sheet: the sheet shows its own.
            if KeyboardRouter.shared.visibleInSheet("input-check") {
                JarvisKeyboardView()
                    .frame(height: JarvisKeyboardView.height(width: 600))
                    .padding(6)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { InputDiagnostics.shared.note("Input check opened") }
    }

    // A second way to type, in a standard system text field: if this works and the one in the
    // chat does not, the chat's field is the problem; if neither does, the keyboard is.
    private var typeSection: some View {
        Section {
            TextField(ko ? "여기에 입력해 보십시오" : "Type here to test", text: $testText)
                .submitLabel(.send)
                .onSubmit { sendTest() }
                .jarvisKeyboard(id: "input-check", text: $testText, focused: $testFocused, submit: { _ in sendTest() })
            Picker(ko ? "쿄라 키보드" : "Kyora keyboard", selection: $keyboardMode) {
                Text(ko ? "자동" : "Automatic").tag("auto")
                Text(ko ? "항상" : "Always").tag("always")
                Text(ko ? "끄기" : "Off").tag("off")
            }
            .pickerStyle(.segmented)
            Button {
                sendTest()
            } label: {
                Label(ko ? "쿄라에게 보내기" : "Send to Kyora", systemImage: "arrow.up.circle.fill")
            }
            .disabled(testText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } header: {
            Text(ko ? "입력 시험" : "Typing test")
        } footer: {
            Text(ko ? "여기서 보낸 말도 대화창에 그대로 전달됩니다. 시스템 키보드가 뜨지 않으면(iPadOS 27의 Swift Playgrounds 문제) 쿄라 키보드가 대신 나타납니다. '항상'을 고르면 늘 쿄라 키보드를 씁니다."
                    : "What you send here goes to the conversation like anything typed in the chat. When the system keyboard does not appear (a Swift Playground problem on iPadOS 27) the Kyora keyboard appears instead; \"Always\" uses it every time.")
        }
    }

    private var statusSection: some View {
        Section {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                VStack(alignment: .leading, spacing: 6) {
                    row(BuildInfo.label, "")
                    row(ko ? "마이크 권한" : "Microphone permission", Self.micPermission)
                    row(ko ? "음성 인식 권한" : "Speech permission", Self.speechPermission)
                    row(ko ? "듣기 상태" : "Listening", stateText)
                    row(ko ? "인식기" : "Recogniser", jarvis.speechInput.diagnosticsSummary)
                    row(ko ? "마이크 신호" : "Microphone signal", jarvis.speechInput.microphoneSummary)
                    row(ko ? "마지막으로 들은 단어" : "Last words heard", lastWordsText)
                    row(ko ? "마지막 오류" : "Last error", InputDiagnostics.shared.lastError.isEmpty ? "—" : InputDiagnostics.shared.lastError)
                    row(ko ? "입력칸 크기" : "Text field", InputDiagnostics.shared.fieldSize)
                    row(ko ? "키보드" : "Keyboard", keyboardText)
                    row(ko ? "누구에게 한 말인지" : "Addressee", addresseeText)
                    row(ko ? "목소리 학습" : "Voice profile", jarvis.addressee.voiceSummary)
                }
                .font(.system(size: 13, design: .monospaced))
            }
        } header: {
            Text(ko ? "지금 상태" : "Right now")
        }
    }

    private var actionSection: some View {
        Section {
            Button {
                jarvis.listenNow()
                InputDiagnostics.shared.note("Input check: listening restarted")
            } label: {
                Label(ko ? "듣기 다시 시작" : "Restart listening", systemImage: "arrow.clockwise")
            }
            Button {
                jarvis.speechInput.switchEngine()
            } label: {
                Label(ko ? "다른 음성 인식기로 바꾸기" : "Switch to the other recogniser", systemImage: "arrow.left.arrow.right")
            }
            Button {
                UIPasteboard.general.string = InputDiagnostics.shared.report(recogniser: jarvis.speechInput.diagnosticsSummary,
                                                                             microphone: jarvis.speechInput.microphoneSummary)
                copied = true
            } label: {
                Label(copied ? (ko ? "복사했습니다" : "Copied") : (ko ? "점검 결과 복사" : "Copy the report"), systemImage: "doc.on.doc")
            }
            if let url = URL(string: UIApplication.openSettingsURLString) {
                Link(destination: url) {
                    Label(ko ? "설정 앱 열기 (권한)" : "Open Settings (permissions)", systemImage: "gearshape")
                }
            }
        } header: {
            Text(ko ? "조치" : "Actions")
        } footer: {
            Text(ko ? "기록 파일: 파일 앱 › Kyora › Logs › input.txt" : "Log file: Files › Kyora › Logs › input.txt")
        }
    }

    /// What the start-up guard switched off after a crash, with a way to switch it back on.
    @ViewBuilder
    private var startupSection: some View {
        let off: [String] = StartupGuard.disabled.sorted()
        if !off.isEmpty || StartupGuard.previousFailure != nil {
            Section {
                if let failed = StartupGuard.previousFailure {
                    row(ko ? "지난 실행이 끝난 단계" : "Previous launch ended in", failed)
                }
                ForEach(off, id: \.self) { name in
                    Button {
                        jarvis.enableStartupStep(name)
                        reenabled.insert(name)
                    } label: {
                        let title: String = reenabled.contains(name) ? (ko ? "다시 켰습니다: " : "Switched back on: ") : (ko ? "다시 켜기: " : "Switch back on: ")
                        Label(title + name, systemImage: "power")
                    }
                }
            } header: {
                Text(ko ? "안전 시작" : "Safe start")
            } footer: {
                Text(ko ? "시작하다가 앱이 꺼진 기능은 다음 실행에서 자동으로 꺼집니다. 새 버전에서는 다시 시도합니다."
                        : "A feature that ended the app while starting is switched off at the next launch; a new build tries it again.")
            }
        }
    }

    private var eventSection: some View {
        let events: [InputDiagnostics.Event] = Array(InputDiagnostics.shared.events.suffix(40).reversed())
        return Section {
            ForEach(events) { (event: InputDiagnostics.Event) in
                eventRow(event)
            }
        } header: {
            Text(ko ? "최근 입력 기록" : "Latest input events")
        }
    }

    private func eventRow(_ event: InputDiagnostics.Event) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(InputDiagnostics.shared.stamp(event.time))
                .foregroundStyle(.secondary)
            Text(event.text)
        }
        .font(.system(size: 12, design: .monospaced))
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value).multilineTextAlignment(.trailing)
        }
    }

    private func sendTest() {
        let text = testText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        InputDiagnostics.shared.note("Input check: typing test sent (\(text.count) characters)")
        testText = ""
        jarvis.submit(text, modality: .text)
    }

    private var stateText: String {
        if jarvis.micMuted { return ko ? "마이크 꺼짐" : "microphone off" }
        let awake: String = jarvis.isAwake ? (ko ? "깨어 있음" : "awake") : (ko ? "대기" : "asleep")
        return String(describing: jarvis.voiceState) + " · " + awake
    }

    private var lastWordsText: String {
        guard let date = InputDiagnostics.shared.lastWords else { return ko ? "아직 없음" : "none yet" }
        let seconds = Int(Date().timeIntervalSince(date))
        return ko ? "\(seconds)초 전" : "\(seconds) s ago"
    }

    /// The mode and the last decision ("for me 0.92: a command, a request").
    private var addresseeText: String {
        let mode: String = jarvis.addresseeMode.rawValue
        guard let v = jarvis.addressee.lastVerdict else { return mode }
        let who: String = v.directed ? (ko ? "제게" : "for me") : (ko ? "다른 분께" : "someone else")
        let cues: String = v.cues.map { AddresseeDetector.cueName($0, korean: ko) }.joined(separator: ", ")
        return mode + " · " + who + " " + String(format: "%.2f", v.probability) + (cues.isEmpty ? "" : ": " + cues)
    }

    private var keyboardText: String {
        let d = InputDiagnostics.shared
        return d.keyboardLift > 0 ? d.keyboard + " · lifted \(Int(d.keyboardLift)) pt" : d.keyboard
    }

    static var micPermission: String {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return "granted"
        case .denied: return "DENIED"
        case .undetermined: return "not asked yet"
        @unknown default: return "unknown"
        }
    }

    static var speechPermission: String {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return "granted"
        case .denied: return "DENIED"
        case .restricted: return "RESTRICTED"
        case .notDetermined: return "not asked yet"
        @unknown default: return "unknown"
        }
    }
}
