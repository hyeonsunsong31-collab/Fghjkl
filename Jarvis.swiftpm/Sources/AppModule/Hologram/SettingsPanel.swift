import KyoraCore
import SwiftUI

/// Settings: language, voices, models, background behaviour and setup guides.
struct SettingsPanel: View {
    @Environment(JarvisController.self) private var jarvis
    @State private var idleMinutes: Double = 0
    @State private var showGuide = false
    @State private var echoCancellation = AudioEngineHub.voiceProcessingPreferred
    private var ko: Bool { jarvis.currentLanguage == .korean }

    // Each section is its own small view property so the body type-checks quickly
    // with the Swift compiler bundled in Swift Playground.
    var body: some View {
        PanelContainer(title: ko ? "설정" : "Settings", icon: "gearshape.fill", close: { jarvis.showPanel(nil) }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    languageSection
                    voiceSection
                    listeningSection
                    addresseeSection
                    modelSection
                    codingStatsSection
                    presenceSection
                    permissionSection
                }
                .foregroundStyle(.white)
            }
        }
        .erased()
        .onAppear { idleMinutes = Double(jarvis.records.setting("idleMinutes") ?? "0") ?? 0 }
        .sheet(isPresented: $showGuide) { SetupGuideView().environment(jarvis) }
    }

    private var languageBinding: Binding<LanguageMode> {
        Binding(get: { jarvis.languageMode }, set: { jarvis.setLanguageMode($0) })
    }

    private var languageSection: some View {
        group(ko ? "언어" : "Language") {
            Picker("", selection: languageBinding) {
                Text(ko ? "자동 (입력 언어 따라)" : "Automatic").tag(LanguageMode.auto)
                Text("한국어").tag(LanguageMode.korean)
                Text("English").tag(LanguageMode.english)
            }
            .pickerStyle(.segmented)
        }
    }

    private var voiceSummary: String {
        let korean: String = SpeechOutputService.voiceSummary(for: .korean)
        let english: String = SpeechOutputService.voiceSummary(for: .english)
        return ko ? "한국어 음성: \(korean) · 영어 시스템 대체 음성: \(english)" : "Korean voice: \(korean) · English fallback: \(english)"
    }

    // Small named parts: Swift Playground type-checks each expression under a tight memory limit.
    private var voiceSection: some View {
        let title: String = ko ? "영국 여성 음성 (Kokoro 뉴럴 · 로봇 에코 질감)" : "British lady voice (Kokoro neural · robotic echo texture)"
        return group(title) {
            voiceStatus
            voicePicker
            voiceInstall
            Text(voiceSummary).font(Holo.mono(10)).foregroundStyle(Holo.ice.opacity(0.6))
            voiceHint
        }
    }

    @ViewBuilder
    private var voiceStatus: some View {
        Text(jarvis.kokoroStatus).font(Holo.mono(11)).foregroundStyle(Holo.ice.opacity(0.8))
        if let p = jarvis.kokoroProgress { ProgressView(value: p).tint(Holo.cyan) }
    }

    private var voicePicker: some View {
        HStack {
            ForEach(KokoroEngine.britishVoices, id: \.self) { (voice: String) in
                voiceButton(voice)
            }
        }
    }

    @ViewBuilder
    private var voiceInstall: some View {
        if !KokoroEngine.isInstalled && jarvis.kokoroProgress == nil {
            let title: String = ko ? "Kokoro 음성 내려받기 (약 95MB, 1회)" : "Download Kokoro voice (~95 MB, once)"
            Button(title) { () -> Void in
                jarvis.installKokoro()
            }
            .buttonStyle(.borderedProminent)
            .tint(Holo.cyan)
        }
    }

    private var voiceHint: some View {
        let text: String = ko ? "더 자연스러운 한국어 여성 음성은 설정 › 손쉬운 사용 › 음성 콘텐츠 › 음성에서 '고품질' 음성을 내려받으면 자동 적용됩니다."
                    : "Higher-quality system voices can be downloaded in Settings › Accessibility › Spoken Content › Voices."
        return Text(text).font(.system(size: 11, design: .rounded)).foregroundStyle(Holo.ice.opacity(0.6))
    }

    private func voiceButton(_ voice: String) -> some View {
        let selected: Bool = jarvis.englishVoice == voice
        let title: String = voice.replacingOccurrences(of: "bf_", with: "").capitalized
        return Button(title) {
            jarvis.setEnglishVoice(voice)
            jarvis.speech.speak("Good evening, sir. This is my voice.", language: .english)
        }
        .font(Holo.mono(11, .bold))
        .foregroundStyle(selected ? Holo.deep : Holo.cyan)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Capsule().fill(selected ? Holo.cyan : Holo.cyan.opacity(0.12)))
    }

    private var appleIntelligenceLabel: some View {
        let available: Bool = jarvis.appleFM.isAvailable
        let text: String = available
            ? (ko ? "Apple Intelligence: 사용 가능" : "Apple Intelligence: available")
            : "Apple Intelligence: " + (jarvis.appleFM.unavailableReason ?? "—")
        return Label(text, systemImage: available ? "checkmark.seal.fill" : "exclamationmark.triangle")
            .font(Holo.mono(11))
            .foregroundStyle(available ? Holo.green : Holo.amber)
    }

    private var deepThinkBinding: Binding<Bool> {
        Binding(get: { jarvis.deepThinkEnabled }, set: { jarvis.setDeepThink($0) })
    }

    private var modelSection: some View {
        let size: String = jarvis.deepThink.recommendedVariant.sizeText
        let downloadTitle: String = ko ? "심층 사고 모델 내려받기 (\(size), 1회)" : "Download Deep-Think model (\(size), once)"
        let status: String = (ko ? "심층 사고 모델: " : "Deep-Think model: ") + jarvis.deepThink.statusText
        return group(ko ? "언어 모델" : "Language models") {
            appleIntelligenceLabel
            Text(status).font(Holo.mono(11)).foregroundStyle(Holo.ice.opacity(0.8))
            if let p = jarvis.deepThink.progress { ProgressView(value: p).tint(Holo.amber) }
            if !jarvis.deepThink.isInstalled && jarvis.deepThink.progress == nil {
                Button(downloadTitle) { jarvis.deepThink.install() }
                    .buttonStyle(.borderedProminent).tint(Holo.amber)
            }
            Toggle(ko ? "심층 사고 모드" : "Deep-think mode", isOn: deepThinkBinding)
                .tint(Holo.amber)
        }
    }

    private var pipBinding: Binding<Bool> {
        Binding(get: { PresenceManager.shared.pipEnabled }, set: { PresenceManager.shared.pipEnabled = $0 })
    }

    private var presenceSection: some View {
        let minutes: String = idleMinutes < 1 ? (ko ? "안 함" : "never") : "\(Int(idleMinutes))" + (ko ? "분" : " min")
        return group(ko ? "상주·백그라운드" : "Presence") {
            HStack {
                Text(ko ? "대화 후 대기 전환까지" : "Return to standby after").font(.system(size: 13))
                Slider(value: $idleMinutes, in: 0...60, step: 1) { _ in jarvis.records.setSetting("idleMinutes", String(Int(idleMinutes))) }
                Text(minutes).font(Holo.mono(11))
            }
            Toggle(ko ? "앱 밖에서 떠 있는 홀로그램(PiP)" : "Floating hologram outside the app (PiP)", isOn: pipBinding)
                .tint(Holo.cyan)
            Button(ko ? "앱 밖 웨이크·자동 실행 설정 가이드" : "Wake & auto-start setup guide") { showGuide = true }
                .foregroundStyle(Holo.cyan)
        }
    }

    private var echoBinding: Binding<Bool> {
        Binding(get: { echoCancellation }, set: { (on: Bool) in
            echoCancellation = on
            AudioEngineHub.shared.setVoiceProcessing(on)
            jarvis.speechInput.ensureListening(restart: true)
        })
    }

    private var listeningSection: some View {
        group(ko ? "음성 듣기" : "Listening") {
            Toggle(ko ? "에코 제거 (음성 처리)" : "Echo cancellation (voice processing)", isOn: echoBinding)
            Text(ko ? "마이크가 소리를 못 듣는 기기에서는 자동으로 꺼집니다. 끄면 제 목소리가 마이크에 들어갈 수 있습니다."
                    : "Turned off automatically if it silences the microphone. When off, my own voice may reach the microphone.")
                .font(.system(size: 11, design: .rounded)).foregroundStyle(Holo.ice.opacity(0.6))
            Button(ko ? "음성 인식 다시 시작" : "Restart listening") {
                jarvis.speechInput.ensureListening(restart: true)
                jarvis.statusNote = ko ? "음성 인식을 다시 시작했습니다" : "Listening restarted"
            }
            .foregroundStyle(Holo.cyan)
        }
    }

    private var addresseeBinding: Binding<AddresseeDetector.Mode> {
        Binding(get: { jarvis.addresseeMode }, set: { jarvis.setAddresseeMode($0) })
    }

    private var attentionBinding: Binding<Bool> {
        Binding(get: { jarvis.attentionEnabled }, set: { jarvis.setAttention($0) })
    }

    /// Whom Kyora answers: it tells speech meant for it from speech to other people.
    private var addresseeSection: some View {
        let learned: String = jarvis.addressee.voiceSummary
        let corrections: Int = jarvis.addressee.correctionCount
        let status: String = ko ? "목소리: \(learned) · 바로잡아 주신 횟수 \(corrections)" : "Voice: \(learned) · corrections \(corrections)"
        return group(ko ? "누구에게 하는 말인지 구별" : "Who you are talking to") {
            Picker("", selection: addresseeBinding) {
                Text(ko ? "똑똑하게" : "Smart").tag(AddresseeDetector.Mode.smart)
                Text(ko ? "이름 부를 때만" : "Only by name").tag(AddresseeDetector.Mode.nameOnly)
                Text(ko ? "모든 말" : "Everything").tag(AddresseeDetector.Mode.everything)
            }
            .pickerStyle(.segmented)
            Text(ko ? "'똑똑하게'는 말의 내용(부탁·질문인지, 다른 분 이름을 불렀는지), 대화 흐름, 목소리로 저에게 하신 말인지 판단합니다. 다른 분과의 대화에는 끼어들지 않습니다. 잘못 판단하면 \"너한테 한 말이야\" 또는 \"너한테 한 말 아니야\"라고 말씀해 주시면 배웁니다."
                    : "Smart weighs the words (a request or question, someone else's name), the flow of the conversation and your voice to tell what is meant for me, and stays out of your conversations with others. If I get it wrong, say \"I was talking to you\" or \"I wasn't talking to you\" and I learn.")
                .font(.system(size: 11, design: .rounded)).foregroundStyle(Holo.ice.opacity(0.6))
            Toggle(ko ? "저를 바라보며 말씀하시는지 보기 (전면 카메라)" : "Notice when you look at me (front camera)", isOn: attentionBinding)
            Text(ko ? "깨어 있는 동안 1초에 몇 번 얼굴 방향만 확인하며 영상은 저장하지 않습니다." : "While I am awake, only the direction of your face is checked a few times a second; no images are kept.")
                .font(.system(size: 11, design: .rounded)).foregroundStyle(Holo.ice.opacity(0.6))
            Text(status).font(Holo.mono(10)).foregroundStyle(Holo.ice.opacity(0.7))
            Button(ko ? "배운 것 초기화" : "Forget what I learned") { jarvis.resetAddresseeLearning() }
                .foregroundStyle(Holo.cyan)
        }
    }

    private var permissionSection: some View {
        group(ko ? "권한" : "Permissions") {
            Button(ko ? "iOS 설정에서 Kyora 권한 열기" : "Open Kyora permissions in iOS Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { Task { await URLOpener.open(url) } }
            }
            .foregroundStyle(Holo.cyan)
        }
    }

    // MARK: Vibe-coding stats (measured)

    // Small named parts: Swift Playground type-checks each expression under a tight memory limit.
    private var codingStatsSection: some View {
        let title: String = ko ? "바이브 코딩 스탯 (기기에서 실측)" : "Vibe-coding stats (measured on this device)"
        return group(title) {
            statsHeadline
            statsActivity
            statsNote
            statsExplanation
        }
        .onAppear { () -> Void in
            CodingStats.shared.measureIfNeeded(deepThink: jarvis.deepThink, korean: ko)
        }
    }

    @ViewBuilder
    private var statsHeadline: some View {
        if let run = CodingStats.shared.last {
            statsResult(run)
        } else if !CodingStats.shared.running {
            Text(ko ? "아직 측정 결과가 없습니다." : "Not measured yet.").font(Holo.mono(11)).foregroundStyle(Holo.ice.opacity(0.7))
        }
    }

    private func statsResult(_ run: CodingBench.Run) -> some View {
        let pct: Int = Int((run.rate * 100).rounded())
        let passed: String = ko ? "통과 \(run.passed)/\(run.total) 과제 · \(pct)%" : "Passed \(run.passed)/\(run.total) tasks · \(pct)%"
        let first: String = ko ? "첫 답에 바로 통과 \(run.firstTry)/\(run.total) · 엔진: \(run.engine)"
                               : "Right on the first answer \(run.firstTry)/\(run.total) · engine: \(run.engine)"
        let when: String = run.date.formatted(date: .abbreviated, time: .shortened)
        return VStack(alignment: .leading, spacing: 8) {
            Text(passed).font(Holo.mono(15, .bold)).foregroundStyle(Holo.cyan)
            Text(first).font(Holo.mono(11)).foregroundStyle(Holo.ice.opacity(0.85))
            ForEach(BenchTask.Tier.allCases, id: \.self) { (tier: BenchTask.Tier) in
                tierLine(run, tier)
            }
            Text(when).font(Holo.mono(10)).foregroundStyle(Holo.ice.opacity(0.55))
        }
    }

    private func tierLine(_ run: CodingBench.Run, _ tier: BenchTask.Tier) -> some View {
        let t: (passed: Int, total: Int) = run.tier(tier)
        let line: String = "\(tierName(tier)) \(t.passed)/\(t.total)"
        return Text(line).font(Holo.mono(11)).foregroundStyle(Holo.ice.opacity(0.8))
    }

    @ViewBuilder
    private var statsActivity: some View {
        if CodingStats.shared.running {
            statsProgress
        } else {
            measureButton
        }
    }

    private var statsProgress: some View {
        let stats: CodingStats = CodingStats.shared
        let count: Int = CodingBench.tasks.count
        let line: String = ko ? "측정 중 \(stats.done)/\(count) · \(stats.current)" : "Measuring \(stats.done)/\(count) · \(stats.current)"
        return VStack(alignment: .leading, spacing: 8) {
            ProgressView(value: Double(stats.done), total: Double(count)).tint(Holo.cyan)
            Text(line).font(Holo.mono(10)).foregroundStyle(Holo.ice.opacity(0.7))
        }
    }

    private var measureButton: some View {
        let again: Bool = CodingStats.shared.last != nil
        let title: String
        if again {
            title = ko ? "다시 측정" : "Measure again"
        } else {
            title = ko ? "측정" : "Measure"
        }
        return Button(title) { () -> Void in
            CodingStats.shared.measure(deepThink: jarvis.deepThink, korean: ko)
        }
        .font(Holo.mono(11, .bold))
        .buttonStyle(.bordered)
        .tint(Holo.cyan)
    }

    @ViewBuilder
    private var statsNote: some View {
        if !CodingStats.shared.message.isEmpty {
            Text(CodingStats.shared.message).font(Holo.mono(10)).foregroundStyle(Holo.amber)
        }
    }

    private var statsExplanation: some View {
        let text: String = ko ? "JavaScript 과제 24개(쉬움·보통·어려움 각 8개)를 기기 안 모델이 직접 풀고, 모델이 보지 못한 숨겨진 테스트 146개로 채점합니다. 모델은 문제와 예시만 보며, 틀리면 예시로만 다섯 번까지 고칩니다(스튜디오 코딩 에이전트와 같은 최대 6번). 숫자는 이 측정에서만 나오며 손으로 넣은 값이 없습니다. Opus 5.5 같은 클라우드 모델은 실행하지 않으므로 비교 수치는 표시하지 않습니다."
                    : "24 JavaScript tasks (8 easy, 8 medium, 8 hard) are solved by the on-device model and scored by 146 hidden tests it never sees. It gets the task and examples only, and may fix its answer up to five times from the examples (the same six-answer budget as the studio's coding agent). Every number comes from this measurement; none is written in by hand. No cloud model such as Opus 5.5 is run, so no comparison with one is shown."
        return Text(text)
            .font(.system(size: 11, design: .rounded))
            .foregroundStyle(Holo.ice.opacity(0.6))
    }

    private func tierName(_ tier: BenchTask.Tier) -> String {
        switch tier {
        case .easy: return ko ? "쉬움" : "Easy"
        case .medium: return ko ? "보통" : "Medium"
        case .hard: return ko ? "어려움" : "Hard"
        }
    }

    private func group<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HUDLabel(text: title, color: Holo.amber, size: 10)
            content()
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.03)))
        .erased()
    }
}

/// Step-by-step guide for the iOS-level integrations that apps cannot set up themselves.
struct SetupGuideView: View {
    @Environment(JarvisController.self) private var jarvis
    @Environment(\.dismiss) private var dismiss
    private var ko: Bool { jarvis.currentLanguage == .korean }

    var body: some View {
        NavigationStack {
            List {
                shortcutSection
                assistiveSection
                autoStartSection
                wallpaperSection
                bridgeSection
            }
            .erased()
            .navigationTitle(ko ? "설정 가이드" : "Setup guide")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(ko ? "닫기" : "Done") { dismiss() } } }
        }
    }

    private var shortcutSection: some View {
        Section(ko ? "1. \"Wake up Kyora\" 단축어 만들기 (Siri·어디서나 깨우기)" : "1. Create the \"Wake up Kyora\" shortcut (Siri, anywhere)") {
            Text(ko ? "단축어 앱 › + › '동작 추가' › 'URL 열기' 선택 › URL에 kyora://wake 입력 › 이름을 'Wake up Kyora'로 저장합니다. 이제 \"Siri야, Wake up Kyora\"라고 말하면 어느 화면에서든 쿄라가 깨어납니다."
                    : "Shortcuts › + › Add Action › 'Open URL' › enter kyora://wake › name it 'Wake up Kyora'. Now \"Siri, Wake up Kyora\" wakes me from anywhere.")
            Button(ko ? "단축어 앱 열기" : "Open Shortcuts") { Task { await ShortcutsBridge.openCreateShortcut() } }
        }
    }

    private var assistiveSection: some View {
        Section(ko ? "2. 항상 떠 있는 비상 웨이크 버튼 (AssistiveTouch)" : "2. Always-on-screen wake button (AssistiveTouch)") {
            Text(ko ? "설정 › 손쉬운 사용 › 터치 › AssistiveTouch 켜기 › '단일 탭'을 'Wake up Kyora's 단축어로 지정합니다. 모든 앱 위에 떠 있는 버튼 한 번으로 쿄라를 깨웁니다."
                    : "Settings › Accessibility › Touch › AssistiveTouch on › set Single-Tap to the 'Wake up Kyora's shortcut. A floating button over every app wakes me with one tap.")
            Text(ko ? "같은 단축어를 제어 센터, 뒷면 탭(손쉬운 사용 › 터치 › 뒷면 탭), 아이폰 동작 버튼에도 지정할 수 있습니다."
                    : "Assign the same shortcut to Control Center, Back Tap (Accessibility › Touch › Back Tap) or the iPhone Action button.")
        }
    }

    private var autoStartSection: some View {
        Section(ko ? "3. 자동 실행에 가장 가까운 설정" : "3. Closest thing to auto-start") {
            Text(ko ? "iOS는 전원을 켤 때 앱을 자동 실행하는 기능을 허용하지 않습니다. 대신 단축어 › 자동화 › '충전기 연결 시' 또는 '특정 시간' › 'Wake up Kyora's 실행 › '즉시 실행'으로 설정하면 자동으로 깨어납니다."
                    : "iOS never lets apps launch at power-on. Instead: Shortcuts › Automation › 'When charger connects' or 'Time of Day' › run 'Wake up Kyora's › Run Immediately.")
        }
    }

    private var wallpaperSection: some View {
        Section(ko ? "4. 3D 공간을 배경화면으로" : "4. 3D workspace as wallpaper") {
            Text(ko ? "\"배경화면으로 저장해\"라고 말하면 사진 앨범 'Kyora Space'에 저장됩니다. 단축어 › 자동화 › '앱을 닫을 때(Kyora)' › '사진 찾기: 앨범 Kyora Space, 최신 1개' › '배경화면 설정'을 추가하면 자동으로 바탕화면이 바뀝니다."
                    : "Say \"set as wallpaper\" to save into the 'Kyora Space' album. Add an automation: 'When Kyora is closed' › 'Find Photos (album Kyora Space, latest 1)' › 'Set Wallpaper'.")
        }
    }

    private var bridgeSection: some View {
        Section(ko ? "5. Kyora Bridge (시스템 설정·다른 앱 제어)" : "5. Kyora Bridge (system settings & other apps)") {
            Text(ko ? "docs/SHORTCUTS.ko.md의 레시피대로 'Kyora Bridge' 단축어를 만들면 와이파이·블루투스·집중 모드·다크 모드·메시지 전송·홈 장비·다른 앱의 동작까지 음성으로 제어할 수 있습니다."
                    : "Build the 'Kyora Bridge' shortcut from docs/SHORTCUTS.ko.md to control Wi-Fi, Bluetooth, Focus, Dark Mode, messages, Home accessories and other apps' actions by voice.")
        }
    }
}

/// First-launch onboarding: permissions, models and guides.
struct OnboardingPanel: View {
    @Environment(JarvisController.self) private var jarvis
    @State private var step = 0
    /// Korean when Kyora speaks Korean or the device's first language is Korean. (Statements,
    /// not one expression: Swift Playground's type-checker memory limit.)
    private var ko: Bool {
        if case .korean = jarvis.currentLanguage { return true }
        guard let first = Locale.preferredLanguages.first else { return false }
        return first.hasPrefix("ko")
    }

    // Small named parts: Swift Playground type-checks each expression under a tight memory limit.
    var body: some View {
        VStack(spacing: 18) {
            ArcCore(phase: .listening, level: 0.3, size: 140)
            Text("K.Y.O.R.A").font(Holo.display(30, .bold)).foregroundStyle(Holo.cyan).holoGlow()
            Text(tagline).font(Holo.mono(12)).foregroundStyle(Holo.ice.opacity(0.8))
            stepContent.erased()
        }
        .padding(28)
        .frame(maxWidth: 560)
        .holoPanel(corner: 20)
    }

    private var tagline: String {
        ko ? "완전 로컬 에이전틱 AI · 영국 숙녀 집사" : "Fully on-device agentic AI · your British butler"
    }

    @ViewBuilder
    private var stepContent: some View {
        switch step {
        case 0: permissionsStep
        case 1: voiceStep
        default: finishStep
        }
    }

    @ViewBuilder
    private var permissionsStep: some View {
        onboardingText(ko ? "마이크·음성 인식·카메라·알림 권한을 허용하면 \"Wake up Kyora\" 음성 웨이크, 음성 대화, 손동작 3D 조작, 타이머를 사용할 수 있습니다."
                                      : "Allow microphone, speech recognition, camera and notifications for voice wake, conversation, gesture control and timers.")
        Button(ko ? "권한 허용" : "Grant permissions") { () -> Void in
            grantPermissions()
        }
        .buttonStyle(.borderedProminent).tint(Holo.cyan)
    }

    private func grantPermissions() {
        Task { @MainActor in
            _ = await jarvis.speechInput.requestAuthorization()
            _ = await DeviceControls.requestNotificationPermission()
            step = 1
        }
    }

    @ViewBuilder
    private var voiceStep: some View {
        onboardingText(ko ? "영국 여성 음성(Kokoro)을 한 번만 내려받으면(약 95MB) 이후 완전 오프라인으로 동작합니다. 지금 내려받지 않으면 시스템 음성을 사용합니다."
                                      : "Download the British lady voice (Kokoro, ~95 MB) once; afterwards everything runs offline. Otherwise the system voice is used.")
        HStack {
            Button(ko ? "내려받기" : "Download") { () -> Void in downloadVoice() }.buttonStyle(.borderedProminent).tint(Holo.cyan)
            Button(ko ? "나중에" : "Later") { () -> Void in step = 2 }.foregroundStyle(Holo.ice)
        }
    }

    private func downloadVoice() {
        jarvis.installKokoro()
        step = 2
    }

    @ViewBuilder
    private var finishStep: some View {
        onboardingText(ko ? "앱 밖에서도 깨우려면 설정 › 가이드의 'Wake up Kyora's 단축어와 AssistiveTouch 설정을 해 주십시오. 언제든 화면 오른쪽 아래 비상 웨이크 버튼으로 깨울 수 있습니다."
                                      : "To wake me outside the app, follow the 'Wake up Kyora's shortcut and AssistiveTouch guide in Settings. The emergency wake button is always at the bottom right.")
        Button(ko ? "시작하기" : "Begin") { () -> Void in
            jarvis.completeOnboarding()
        }
        .buttonStyle(.borderedProminent).tint(Holo.cyan)
    }

    private func onboardingText(_ s: String) -> some View {
        Text(s).font(.system(size: 15, design: .rounded)).foregroundStyle(.white.opacity(0.9)).multilineTextAlignment(.center)
    }
}
