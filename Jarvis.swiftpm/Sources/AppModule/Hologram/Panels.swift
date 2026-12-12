import KyoraCore
import SwiftUI

/// Container for side panels.
struct PanelContainer<Content: View>: View {
    let title: String
    let icon: String
    let close: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: icon).foregroundStyle(Holo.cyan).holoGlow(radius: 5)
                HUDLabel(text: title, color: Holo.cyan, size: 12)
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(Holo.ice)
                        .frame(width: 30, height: 30).background(Circle().fill(Color.white.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.escape, modifiers: [])
            }
            content
        }
        .padding(14)
        .holoPanel()
    }
}

// MARK: - History (every record)

struct HistoryPanel: View {
    @Environment(JarvisController.self) private var jarvis
    @State private var tab = 0
    @State private var search = ""
    @FocusState private var searchFocused: Bool
    @State private var messages: [RecordKeeper.MessageRecord] = []
    @State private var runs: [RecordKeeper.RunRecord] = []
    @State private var artifacts: [RecordKeeper.ArtifactRecord] = []
    @State private var stats = RecordKeeper.Stats()
    @State private var selectedRun: RecordKeeper.RunRecord?
    @State private var exportedURL: URL?

    private var ko: Bool { jarvis.currentLanguage == .korean }

    var body: some View {
        PanelContainer(title: ko ? "전체 기록" : "Complete record", icon: "clock.arrow.circlepath", close: { jarvis.showPanel(nil) }) {
            statsLine
            tabPicker
            if tab == 0 { searchField }
            ScrollView { recordList }
            footer
        }
        .onAppear(perform: reload)
        .onChange(of: tab) { _, _ in reload() }
    }

    private var statsLine: some View {
        let text: String = ko
            ? "명령 \(stats.commands) · 작업 \(stats.runs) · 메시지 \(stats.messages) · 설명 \(stats.explanations) · 파일 \(stats.artifacts)"
            : "Commands \(stats.commands) · Runs \(stats.runs) · Messages \(stats.messages) · Explanations \(stats.explanations) · Files \(stats.artifacts)"
        return Text(text).font(Holo.mono(10)).foregroundStyle(Holo.ice.opacity(0.7))
    }

    private var tabPicker: some View {
        Picker("", selection: $tab) {
            Text(ko ? "대화" : "Conversation").tag(0)
            Text(ko ? "작업" : "Tasks").tag(1)
            Text(ko ? "파일" : "Files").tag(2)
        }
        .pickerStyle(.segmented)
    }

    private var searchField: some View {
        TextField(ko ? "검색" : "Search", text: $search)
            .textFieldStyle(.roundedBorder)
            .onSubmit(reload)
            .jarvisKeyboard(id: "history-search", text: $search, focused: $searchFocused, submit: { _ in reload() })
        .erased()
    }

    // Small named parts: Swift Playground type-checks each expression under a tight memory limit.
    private var recordList: some View {
        LazyVStack(alignment: .leading, spacing: 8) {
            records
        }
        .erased()
    }

    @ViewBuilder
    private var records: some View {
        switch tab {
        case 0: messageRows
        case 1: runRows
        default: artifactRows
        }
    }

    private var messageRows: some View {
        ForEach(messages) { (m: RecordKeeper.MessageRecord) in
            HistoryMessageRow(message: m)
        }
    }

    private var runRows: some View {
        ForEach(runs) { (r: RecordKeeper.RunRecord) in
            runRow(r)
        }
    }

    private func runRow(_ r: RecordKeeper.RunRecord) -> some View {
        let expanded: Bool = selectedRun?.id == r.id
        return HistoryRunRow(run: r, expanded: expanded, language: jarvis.currentLanguage) { () -> Void in
            toggleRun(r)
        }
    }

    private func toggleRun(_ r: RecordKeeper.RunRecord) {
        let open: Bool = selectedRun?.id == r.id
        selectedRun = open ? nil : r
    }

    private var artifactRows: some View {
        ForEach(artifacts) { (a: RecordKeeper.ArtifactRecord) in
            HistoryArtifactRow(artifact: a)
        }
    }

    private var footer: some View {
        HStack {
            exportButton
            if let url = exportedURL {
                ShareLink(item: url) { Label(ko ? "공유" : "Share", systemImage: "square.and.arrow.up") }
                    .font(Holo.mono(11)).foregroundStyle(Holo.cyan)
            }
            Spacer()
            Text(ko ? "파일 앱 › Kyora 폴더에도 저장됩니다" : "Also saved in Files › Kyora").font(Holo.mono(9)).foregroundStyle(Holo.ice.opacity(0.5))
        }
        .erased()
    }

    private var exportButton: some View {
        let title: String = ko ? "대화 내보내기" : "Export transcript"
        return Button(title) { () -> Void in
            exportTranscript()
        }
        .font(Holo.mono(11, .bold))
        .foregroundStyle(Holo.cyan)
    }

    private func exportTranscript() {
        exportedURL = RecordKeeper.shared.exportTranscript()
        reload()
    }

    private func reload() {
        let r = RecordKeeper.shared
        messages = r.recentMessages(limit: 200, search: search)
        runs = r.recentRuns(limit: 100)
        artifacts = r.recentArtifacts(limit: 100)
        stats = r.stats()
    }
}

// Rows of the history panel, kept as separate small views so each body type-checks quickly.

private struct HistoryMessageRow: View {
    let message: RecordKeeper.MessageRecord

    var body: some View {
        let isUser: Bool = message.role == "user"
        let stamp: String = message.timestamp.formatted(date: .abbreviated, time: .standard)
        return VStack(alignment: .leading, spacing: 2) {
            HUDLabel(text: "\(message.role) · \(stamp)", color: isUser ? Holo.amber : Holo.cyan, size: 8)
            Text(message.text)
                .font(.system(size: 13, design: .rounded))
                .foregroundStyle(.white.opacity(0.9))
                .textSelection(.enabled)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.03)))
    }
}

private struct HistoryRunRow: View {
    let run: RecordKeeper.RunRecord
    let expanded: Bool
    let language: DetectedLanguage
    let toggle: () -> Void

    private var statusIcon: String {
        switch run.status {
        case "succeeded": return "checkmark.circle.fill"
        case "running": return "circle.dotted"
        default: return "xmark.octagon.fill"
        }
    }

    private var statusColor: Color {
        switch run.status {
        case "succeeded": return Holo.green
        case "running": return Holo.amber
        default: return Holo.red
        }
    }

    private var timing: String {
        let format: String = language == .korean ? "예상 %.1f초 · 실제 %.1f초 · %@" : "est. %.1fs · actual %.1fs · %@"
        let start: String = run.start.formatted(date: .omitted, time: .standard)
        return String(format: format, run.estimated ?? 0, run.actual ?? 0, start)
    }

    var body: some View {
        Button(action: toggle) {
            card
        }
        .buttonStyle(.plain)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 4) {
            titleRow
            Text(timing).font(Holo.mono(10)).foregroundStyle(Holo.ice.opacity(0.6))
            if expanded { details }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.03)))
    }

    private var titleRow: some View {
        HStack {
            Image(systemName: statusIcon).foregroundStyle(statusColor)
            Text(run.title).font(.system(size: 13, weight: .medium, design: .rounded)).foregroundStyle(.white).lineLimit(1)
            Spacer()
            Text(run.action).font(Holo.mono(9)).foregroundStyle(Holo.ice.opacity(0.6))
        }
    }

    @ViewBuilder private var details: some View {
        let explanations: [Explanation] = RecordKeeper.shared.explanations(for: run.id)
        ForEach(Array(explanations.enumerated()), id: \.offset) { (_: Int, e: Explanation) in
            ExplanationCard(explanation: e, language: language)
        }
        if let err = run.error {
            Text(err).font(Holo.mono(10)).foregroundStyle(Holo.red)
        }
    }
}

private struct HistoryArtifactRow: View {
    let artifact: RecordKeeper.ArtifactRecord

    var body: some View {
        HStack {
            Image(systemName: "doc.fill").foregroundStyle(Holo.cyan)
            labels
            Spacer()
            shareButton
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.03)))
    }

    private var labels: some View {
        let fileName: String = artifact.path.components(separatedBy: "/").last ?? artifact.path
        let size: String = ByteCountFormatter.string(fromByteCount: Int64(artifact.size), countStyle: .file)
        let detail: String = "\(artifact.description) · \(size)"
        return VStack(alignment: .leading) {
            Text(fileName).font(.system(size: 13, design: .rounded)).foregroundStyle(.white)
            Text(detail).font(Holo.mono(9)).foregroundStyle(Holo.ice.opacity(0.6))
        }
    }

    private var shareButton: some View {
        let url: URL = JarvisPaths.documents.appendingPathComponent(artifact.path)
        return ShareLink(item: url) {
            Image(systemName: "square.and.arrow.up").foregroundStyle(Holo.cyan)
        }
    }
}

// MARK: - Help

struct HelpPanel: View {
    @Environment(JarvisController.self) private var jarvis
    private var ko: Bool { jarvis.currentLanguage == .korean }

    private var sections: [(String, [String])] {
        ko ? [
            ("깨우기", ["\"Wake up Kyora\" / \"쿄라 일어나\"", "비상 웨이크 버튼(화면 오른쪽 아래)", "\"잘 자\" → 대기"]),
            ("3D 설계", ["\"금색 바퀴 6개와 스포일러가 달린 빨간 스포츠카 만들어\"", "\"파란 지붕에 굴뚝 있는 이층집\" · \"탑 6개인 성\" · \"눈이 빨간 로봇\"",
                        "만든 뒤 고치기: \"바퀴를 금색으로 바꿔\" · \"굴뚝 추가해\" · \"스포일러 빼줘\" · \"다리 두 개 더\"",
                        "\"높이 2미터\" · \"나무 의자\" · \"유리 탁자\" · \"홀로그램 모드\" / \"실사 모드\""]),
            ("3D 공간", ["\"3D 공간 열어줘\"", "\"빨간 큐브 세 개 만들어\" · \"헬멧 만들어\"", "\"세 번 복제해\" · \"두 배로 키워\" · \"왼쪽으로 30cm 옮겨\"",
                        "마우스 왼쪽 드래그로 이동, 가리킨 채 스크롤로 확대/축소", "\"손 인식 켜\" → 엄지·검지로 집어 이동, 양손 간격으로 크기 조절",
                        "\"배경화면으로 저장해\" · \"모델 내보내기\""]),
            ("영상", ["\"고양이가 나비를 쫓는 픽셀 아트 영상 만들어줘\"", "\"노을 지는 해변 강아지 3D 애니메이션\" · \"성으로 걷는 기사 HD-2D 영상\" · \"실사풍 밤 도시 자동차 영상\"",
                     "\"실제 사진으로 바다 영상\" · \"내레이션 넣어줘\" · \"10초\" · \"세로 영상\"", "만든 뒤 고치기: \"더 길게\" · \"밤으로 바꿔줘\" · \"3D로 바꿔줘\""]),
            ("음악·웹", ["\"아이유 노래 틀어줘\" · \"일시정지\" · \"다음 곡\"", "\"서울 날씨 검색해줘\" · \"브라우저 열어\""]),
            ("기기", ["\"카카오톡 열어줘\" · \"손전등 켜\" · \"밝기 50%\"", "\"5분 타이머\" · \"오전 7시 알람\" · \"엄마한테 전화해\"",
                     "\"와이파이 꺼\" (Kyora Bridge 단축어 필요)"]),
            ("대화·설정", ["\"심층 사고 켜\" · \"천천히 말해\" · \"목소리 루이스로 바꿔\"", "\"마이크 꺼\" · \"음성 꺼\" · \"기록 보여줘\" · \"신경망 보여줘\"",
                         "말하는 도중에 말씀하시면 즉시 멈추고 새 요청을 듣습니다"]),
        ] : [
            ("Wake", ["\"Wake up Kyora\"", "Emergency wake button (bottom right)", "\"Go to sleep\" → standby"]),
            ("3D design", ["\"Design a red sports car with six gold wheels and a spoiler\"", "\"A two-storey house with a blue roof and a chimney\" · \"A castle with 6 towers\"",
                           "Refine it: \"Make the wheels gold\" · \"Add a chimney\" · \"Remove the spoiler\" · \"Two more legs\"",
                           "\"2 metres tall\" · \"a wooden chair\" · \"a glass table\" · \"Hologram mode\" / \"Realistic mode\""]),
            ("3D space", ["\"Open the 3D space\"", "\"Make three red cubes\" · \"Build a helmet\"", "\"Clone it twice\" · \"Make it twice as big\" · \"Move it left 30 cm\"",
                          "Left-click drag to move; scroll while pointing to scale", "\"Hand tracking on\" → pinch to grab, spread both hands to scale",
                          "\"Set as wallpaper\" · \"Export the model\""]),
            ("Video", ["\"Make a pixel art video of a cat chasing a butterfly\"", "\"A 3D animation of a dog on a beach at sunset\" · \"An HD-2D video of a knight\" · \"A realistic video of a city at night\"",
                       "\"A video of the ocean with real photos\" · \"With narration\" · \"10 seconds\" · \"Vertical\"", "Then: \"Make it longer\" · \"Now at night\" · \"Make it 3D\""]),
            ("Music & web", ["\"Play Bohemian Rhapsody\" · \"Pause\" · \"Next song\"", "\"Search for the best ramen in Seoul\" · \"Open the browser\""]),
            ("Device", ["\"Open KakaoTalk\" · \"Torch on\" · \"Brightness 50%\"", "\"Timer for 5 minutes\" · \"Alarm at 7am\" · \"Call mum\"",
                        "\"Turn off Wi-Fi\" (needs the Kyora Bridge shortcut)"]),
            ("Conversation", ["\"Deep think on\" · \"Speak slower\" · \"Use the Lewis voice\"", "\"Mute the mic\" · \"Text only\" · \"Show history\" · \"Show the neural core\"",
                              "Speak while I'm talking to interrupt me with a new request"]),
        ]
    }

    // Small named parts: Swift Playground type-checks each expression under a tight memory limit.
    var body: some View {
        let title: String = ko ? "도움말" : "Help"
        return PanelContainer(title: title, icon: "questionmark.circle", close: closePanel) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(sections, id: \.0) { (section: (String, [String])) in
                        sectionView(section)
                    }
                }
            }
        }
    }

    private func closePanel() { jarvis.showPanel(nil) }

    private func sectionView(_ section: (String, [String])) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HUDLabel(text: section.0, color: Holo.amber, size: 10)
            ForEach(section.1, id: \.self) { (line: String) in
                lineButton(line)
            }
        }
        .erased()
    }

    private func lineButton(_ line: String) -> some View {
        Button { () -> Void in
            tryLine(line)
        } label: {
            Text("• " + line).font(.system(size: 13, design: .rounded)).foregroundStyle(.white.opacity(0.9))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
    }

    /// A line that starts with a quoted example runs that example.
    private func tryLine(_ line: String) {
        guard line.hasPrefix("\"") else { return }
        let quoted: String = line.components(separatedBy: "\"").dropFirst().first ?? line
        jarvis.submit(quoted, modality: .button)
    }
}

// MARK: - Browser

struct BrowserPanel: View {
    @Environment(JarvisController.self) private var jarvis
    @State private var address = ""
    @FocusState private var addressFocused: Bool

    // Small named parts: Swift Playground type-checks each expression under a tight memory limit.
    var body: some View {
        let title: String = jarvis.web.title.isEmpty ? "Browser" : jarvis.web.title
        return PanelContainer(title: title, icon: "globe", close: closePanel) {
            toolbar
            if jarvis.web.isLoading { ProgressView(value: jarvis.web.progress).tint(Holo.cyan) }
            page
        }
        .onAppear { () -> Void in
            address = jarvis.web.currentURL?.absoluteString ?? ""
        }
    }

    private func closePanel() { jarvis.showPanel(nil) }

    private var toolbar: some View {
        HStack(spacing: 8) {
            navButton("chevron.left") { jarvis.web.goBack() }
            navButton("chevron.right") { jarvis.web.goForward() }
            addressField
            navButton("arrow.clockwise") { jarvis.web.reload() }
            summariseButton
        }
        .erased()
    }

    private func navButton(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Holo.cyan)
    }

    private var addressField: some View {
        TextField("https:// · search", text: $address)
            .textFieldStyle(.roundedBorder)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .onSubmit(go)
            .jarvisKeyboard(id: "browser-address", text: $address, focused: $addressFocused, submit: { (_: String) -> Void in go() })
        .erased()
    }

    private var summariseButton: some View {
        let request: String = jarvis.currentLanguage == .korean ? "이 페이지 요약해줘" : "Summarise this page"
        return Button { () -> Void in
            jarvis.submit(request, modality: .button)
        } label: {
            Image(systemName: "text.badge.star")
        }
        .buttonStyle(.plain)
        .foregroundStyle(Holo.amber)
    }

    private var page: some View {
        AgentBrowserView(agent: jarvis.web)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Holo.cyan.opacity(0.3)))
    }

    private func go() {
        let text = address.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        Task {
            if text.contains(".") && !text.contains(" "), let url = URL(string: text.hasPrefix("http") ? text : "https://" + text) {
                await jarvis.web.load(url)
            } else {
                _ = await jarvis.web.search(text)
            }
        }
    }
}
