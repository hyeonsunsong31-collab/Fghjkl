import KyoraCore
import SwiftUI
import AVKit
import UIKit
import os

/// The video studio panel: describe a video, pick the look (2D cartoon, pixel art, HD-2D,
/// 3D animation, realistic) and the pictures (animation, free photographs, on-device
/// illustrations), watch it being made, then play, save or share it and ask for changes.
struct VideoPanel: View {
    @Environment(JarvisController.self) private var jarvis
    @Bindable private var studio = VideoStudio.shared
    @State private var requestText: String = ""
    @State private var style: VideoBrief.Style? = nil
    @State private var source: VideoBrief.Source = .procedural
    @State private var player: AVPlayer? = nil
    @State private var playing: String = ""
    @State private var note: String = ""
    @FocusState private var requestFocused: Bool

    private var korean: Bool { jarvis.currentLanguage == .korean }

    var body: some View {
        PanelContainer(title: korean ? "영상 스튜디오" : "Video Studio", icon: "film", close: { jarvis.showPanel(nil) }) {
            ScrollView {
                // Erased parts: short types for Swift Playground's whole-app compile on the iPad.
                VStack(alignment: .leading, spacing: 12) {
                    requestRow.erased()
                    styleRow.erased()
                    sourceRow.erased()
                    if studio.isWorking { progressCard.erased() }
                    resultCard.erased()
                    storyboardList.erased()
                    historyRow.erased()
                }
                .padding(.bottom, 8)
            }
        }
        .erased()
        .onAppear { refreshPlayer() }
        .onChange(of: studio.current?.fileName ?? "") { _, _ in refreshPlayer() }
    }

    // MARK: Request

    private var requestRow: some View {
        HStack(spacing: 8) {
            TextField(korean ? "어떤 영상을 만들까요? (예: 바닷가를 달리는 강아지, 노을)" : "Describe a video (e.g. a dog running on a beach at sunset)",
                      text: $requestText, axis: .vertical)
                .lineLimit(1...3)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("video-request")
                .onSubmit { send(requestText) }
                .jarvisKeyboard(id: "video", text: $requestText, focused: $requestFocused, submit: { text in send(text) })
                .onChange(of: requestText) { _, value in
                    if value.contains("\n") { send(value.replacingOccurrences(of: "\n", with: " ")) }
                }
            Button {
                requestFocused = true
                KeyboardRouter.shared.toggle(for: KeyboardTarget(id: "video", text: $requestText, submit: { text in send(text) }))
            } label: {
                Image(systemName: "keyboard").foregroundStyle(Holo.ice.opacity(0.8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(korean ? "쿄라 키보드" : "Kyora keyboard")
            Button { send(requestText) } label: {
                Image(systemName: "film.stack").foregroundStyle(Holo.cyan)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(korean ? "영상 만들기" : "Make the video")
            .disabled(requestText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private var styleRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(VideoBrief.Style.allCases, id: \.self) { s in
                    styleChip(s)
                }
            }
        }
    }

    private func styleChip(_ s: VideoBrief.Style) -> some View {
        let active: Bool = isActiveStyle(s)
        let name: String = korean ? s.koreanName : s.englishName
        return Button { () -> Void in
            pickStyle(s)
        } label: {
            chipLabel(name, active: active)
        }
        .buttonStyle(.plain)
    }

    private func isActiveStyle(_ s: VideoBrief.Style) -> Bool {
        let current: VideoBrief.Style? = style ?? studio.brief?.style
        guard let c = current else { return false }
        return c == s
    }

    private func pickStyle(_ s: VideoBrief.Style) {
        style = s
        // With a video made, a new look remakes it.
        let typedNothing: Bool = requestText.trimmingCharacters(in: .whitespaces).isEmpty
        if studio.hasVideo && !studio.isWorking && typedNothing {
            studio.restyle(s)
        }
    }

    private func chipLabel(_ name: String, active: Bool) -> some View {
        let fill: Color = active ? Holo.cyan.opacity(0.25) : Color.white.opacity(0.05)
        let edge: Color = active ? Holo.cyan : Holo.cyan.opacity(0.3)
        let ink: Color = active ? Holo.cyan : Holo.ice.opacity(0.8)
        let capsule: Capsule = Capsule()
        return Text(name)
            .font(Holo.mono(11, .bold))
            .foregroundStyle(ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(capsule.fill(fill))
            .overlay(capsule.strokeBorder(edge))
    }

    private var sourceRow: some View {
        Picker("", selection: $source) {
            Text(korean ? "애니메이션" : "Animation").tag(VideoBrief.Source.procedural)
            Text(korean ? "실제 사진" : "Real photos").tag(VideoBrief.Source.internet)
            Text(korean ? "생성 그림" : "Generated art").tag(VideoBrief.Source.generated)
        }
        .pickerStyle(.segmented)
    }

    private func send(_ typed: String) {
        let text: String = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        requestText = ""
        guard !text.isEmpty else { return }
        let ko: Bool = Hangul.hangulRatio(text) > 0.3 || korean
        let language: DetectedLanguage = ko ? .korean : .english
        Log.agent.info("Video panel: request typed (\(text.count, privacy: .public) characters)")
        jarvis.appendMessage(.user, text, language: language)
        let edit: Bool = studio.hasVideo && VideoBrief.isEdit(text)
        let reply: String = edit ? studio.refine(text, korean: ko) : studio.make(text, korean: ko, style: style, source: source == .procedural ? nil : source)
        jarvis.appendMessage(.assistant, reply, language: language)
        jarvis.speech.speak(reply, language: language)
        KeyboardRouter.shared.hide(resign: true)
    }

    // MARK: Progress

    private var stageName: String {
        switch studio.stage {
        case .pictures: return korean ? "사진·그림 준비" : "Gathering pictures"
        case .sound: return korean ? "음악·효과음·내레이션" : "Music, sound and narration"
        case .frames: return korean ? "장면 렌더링" : "Rendering frames"
        case .finishing: return korean ? "파일 마무리" : "Finishing the file"
        case .checking: return korean ? "품질 검사" : "Quality check"
        }
    }

    private var remaining: String {
        guard let start = studio.startedAt, studio.progress > 0.05 else {
            return TimeEstimator.phrase(studio.estimate, language: korean ? .korean : .english)
        }
        let elapsed: Double = Date().timeIntervalSince(start)
        let left: Double = Swift.max(elapsed / studio.progress - elapsed, 1)
        return korean ? "남은 시간 약 \(Int(left.rounded()))초" : "About \(Int(left.rounded())) s left"
    }

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            progressHeader
            ProgressView(value: studio.progress).tint(Holo.cyan)
            Text(remaining).font(Holo.mono(10)).foregroundStyle(Holo.ice.opacity(0.7))
            if let image = studio.preview { previewImage(image) }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.04)))
    }

    private var progressHeader: some View {
        HStack {
            ProgressView().controlSize(.small)
            Text(stageName).font(Holo.mono(11, .bold)).foregroundStyle(Holo.cyan)
            Spacer()
            Button(korean ? "중지" : "Stop") { studio.cancel() }
                .font(Holo.mono(11, .bold))
                .foregroundStyle(Holo.amber)
        }
    }

    private func previewImage(_ image: UIImage) -> some View {
        let pixelArt: Bool = studio.plan?.style == .pixel2D
        let quality: Image.Interpolation = pixelArt ? .none : .medium
        return Image(uiImage: image)
            .resizable()
            .interpolation(quality)
            .aspectRatio(contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: Result

    // Small named parts: Swift Playground type-checks each expression under a tight memory limit.
    @ViewBuilder
    private var resultCard: some View {
        if let r = finishedResult {
            resultBody(r)
        } else if stopped {
            stoppedMessage
        } else if idle {
            emptyHint
        }
    }

    /// The finished video (none while one is being made).
    private var finishedResult: VideoResult? { studio.isWorking ? nil : studio.current }

    private var stopped: Bool {
        switch studio.phase {
        case .failed, .cancelled: return true
        default: return false
        }
    }

    private var idle: Bool { studio.current == nil && !studio.isWorking }

    private var stoppedMessage: some View {
        Text(studio.message).font(Holo.mono(11)).foregroundStyle(Holo.amber)
    }

    private func resultBody(_ r: VideoResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let p = player { videoView(p, r) }
            Text(r.title).font(Holo.mono(13, .bold)).foregroundStyle(Holo.ice)
            Text(details(r)).font(Holo.mono(10)).foregroundStyle(Holo.ice.opacity(0.7))
            reportLine(r)
            actions(r)
            if !note.isEmpty { Text(note).font(Holo.mono(10)).foregroundStyle(Holo.amber) }
            credits(r)
        }
    }

    private func videoView(_ p: AVPlayer, _ r: VideoResult) -> some View {
        let ratio: CGFloat = CGFloat(r.width) / CGFloat(Swift.max(r.height, 1))
        return VideoPlayer(player: p)
            .aspectRatio(ratio, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func reportLine(_ r: VideoResult) -> some View {
        let tint: Color = r.passed ? Holo.green : Holo.amber
        return Text(r.report).font(Holo.mono(10)).foregroundStyle(tint)
    }

    private func actions(_ r: VideoResult) -> some View {
        HStack(spacing: 14) {
            saveButton(r)
            shareButton(r)
            deleteButton(r)
        }
        .font(Holo.mono(11, .bold))
        .foregroundStyle(Holo.cyan)
    }

    private func saveButton(_ r: VideoResult) -> some View {
        Button { () -> Void in
            save(r)
        } label: {
            Label(korean ? "사진에 저장" : "Save to Photos", systemImage: "square.and.arrow.down")
        }
    }

    private func save(_ r: VideoResult) {
        Task { @MainActor in
            note = await studio.saveToPhotos(r)
        }
    }

    private func shareButton(_ r: VideoResult) -> some View {
        ShareLink(item: r.url) {
            Label(korean ? "공유" : "Share", systemImage: "square.and.arrow.up")
        }
    }

    private func deleteButton(_ r: VideoResult) -> some View {
        Button(role: .destructive) { () -> Void in
            studio.delete(r)
        } label: {
            Label(korean ? "삭제" : "Delete", systemImage: "trash")
        }
    }

    @ViewBuilder
    private func credits(_ r: VideoResult) -> some View {
        if !r.credits.isEmpty {
            Text(korean ? "출처" : "Credits").font(Holo.mono(10, .bold)).foregroundStyle(Holo.ice.opacity(0.8))
            ForEach(r.credits, id: \.self) { (line: String) in
                Text(line).font(Holo.mono(9)).foregroundStyle(Holo.ice.opacity(0.6))
            }
        }
    }

    private var emptyHint: some View {
        let text: String = korean ? "말이나 글로 영상을 요청하세요. 인터넷 없이 기기에서 바로 만듭니다."
                                  : "Ask for a video by voice or text. It's made right here on the device, no internet needed."
        return Text(text)
            .font(Holo.mono(11))
            .foregroundStyle(Holo.ice.opacity(0.6))
    }

    private func details(_ r: VideoResult) -> String {
        let style: String = korean ? r.style.koreanName : r.style.englishName
        let seconds: String = String(format: "%.0f", r.seconds)
        let made: String = String(format: "%.0f", r.renderSeconds)
        return korean
            ? "\(style) · \(seconds)초 · \(r.width)×\(r.height) · \(r.fps)fps · \(r.renderer) · 제작 \(made)초"
            : "\(style) · \(seconds) s · \(r.width)×\(r.height) · \(r.fps) fps · \(r.renderer) · made in \(made) s"
    }

    private func refreshPlayer() {
        guard let r = studio.current else {
            player = nil
            playing = ""
            return
        }
        if playing == r.fileName { return }
        playing = r.fileName
        player = AVPlayer(url: r.url)
    }

    // MARK: Storyboard and library

    @ViewBuilder
    private var storyboardList: some View {
        if !studio.storyboard.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(korean ? "스토리보드" : "Storyboard").font(Holo.mono(10, .bold)).foregroundStyle(Holo.ice.opacity(0.8))
                ForEach(Array(studio.storyboard.enumerated()), id: \.offset) { _, line in
                    Text(line).font(Holo.mono(10)).foregroundStyle(Holo.ice.opacity(0.65))
                }
            }
        }
    }

    @ViewBuilder
    private var historyRow: some View {
        if studio.history.count > 1 {
            VStack(alignment: .leading, spacing: 4) {
                Text(korean ? "만든 영상" : "Your videos").font(Holo.mono(10, .bold)).foregroundStyle(Holo.ice.opacity(0.8))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(studio.history) { r in
                            historyTile(r)
                        }
                    }
                }
            }
        }
    }

    private func historyTile(_ r: VideoResult) -> some View {
        Button { studio.select(r) } label: {
            VStack(alignment: .leading, spacing: 2) {
                if let thumb = UIImage(contentsOfFile: r.thumbnailURL.path) {
                    Image(uiImage: thumb).resizable().aspectRatio(16 / 9, contentMode: .fill)
                        .frame(width: 112, height: 63).clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                } else {
                    RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.06)).frame(width: 112, height: 63)
                }
                Text(r.title).font(Holo.mono(9)).lineLimit(1).frame(width: 112, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(studio.current?.id == r.id ? Holo.cyan : Holo.ice.opacity(0.7))
    }
}
