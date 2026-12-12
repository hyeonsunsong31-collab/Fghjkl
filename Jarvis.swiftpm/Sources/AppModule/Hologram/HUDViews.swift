import KyoraCore
import SwiftUI

/// Top status bar of the HUD.
struct StatusBar: View {
    @Environment(JarvisController.self) private var jarvis

    var body: some View {
        // The widest layout that fits: a narrow window (the Swift Playground preview pane, Split
        // View, a phone) drops the extras instead of wrapping every label letter by letter.
        ViewThatFits(in: .horizontal) {
            full
            medium
            compact
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .holoPanel(corner: 10)
    }

    private var full: some View {
        HStack(spacing: 14) {
            identity
            HUDLabel(text: phaseText, color: Holo.phaseColor(jarvis.phase)).fixedSize()
            Spacer(minLength: 8)
            if jarvis.deepThinkEnabled { HUDLabel(text: "DEEP THINK", color: Holo.amber).fixedSize() }
            if let song = jarvis.music.nowPlaying {
                Label(song, systemImage: jarvis.music.isPlaying ? "music.note" : "pause")
                    .font(Holo.mono(10)).foregroundStyle(Holo.ice.opacity(0.8)).lineLimit(1).frame(maxWidth: 180)
            }
            HUDLabel(text: languageText, color: Holo.ice).fixedSize()
            HUDLabel(text: "CTRL \(Int(jarvis.brain.controlScore * 100))%", color: Holo.green).fixedSize()
            clock
        }
        .erased()
    }

    private var medium: some View {
        HStack(spacing: 10) {
            identity
            HUDLabel(text: phaseText, color: Holo.phaseColor(jarvis.phase)).lineLimit(1)
            Spacer(minLength: 6)
            clock
        }
        .erased()
    }

    private var compact: some View {
        HStack(spacing: 8) {
            identity
            Spacer(minLength: 0)
        }
        .erased()
    }

    /// Status light, name and the running build (to tell an old copy of the project from the latest).
    private var identity: some View {
        HStack(spacing: 6) {
            Circle().fill(Holo.phaseColor(jarvis.phase)).frame(width: 8, height: 8).holoGlow(Holo.phaseColor(jarvis.phase), radius: 6)
            HUDLabel(text: "K.Y.O.R.A", color: Holo.cyan, size: 12).fixedSize()
            HUDLabel(text: BuildInfo.label, color: Holo.ice.opacity(0.55), size: 8).fixedSize()
        }
    }

    private var clock: some View {
        TimelineView(.periodic(from: .now, by: 1)) { (ctx: TimelineViewDefaultContext) in
            Text(ctx.date, format: .dateTime.hour().minute().second())
                .font(Holo.mono(11, .semibold)).foregroundStyle(Holo.ice.opacity(0.8))
                .fixedSize()
        }
    }

    private var phaseText: String {
        let ko = jarvis.currentLanguage == .korean
        switch jarvis.phase {
        case .asleep: return ko ? "대기 · \"Wake up Kyora\"" : "STANDBY · SAY \"WAKE UP KYORA\""
        case .listening: return ko ? "듣는 중" : "LISTENING"
        case .thinking: return ko ? "생각 중" : "THINKING"
        case .speaking: return ko ? "말하는 중" : "SPEAKING"
        }
    }

    private var languageText: String {
        switch jarvis.languageMode {
        case .auto: return "AUTO · \(jarvis.currentLanguage.rawValue.uppercased())"
        case .korean: return "KO"
        case .english: return "EN"
        }
    }
}

/// Hand-tracking overlay: fingertip dots and the manipulation reticle.
/// (Small named parts: Swift Playground type-checks each expression under a tight memory limit.)
struct HandOverlay: View {
    @Environment(JarvisController.self) private var jarvis

    var body: some View {
        GeometryReader { (geo: GeometryProxy) in
            overlay(geo.size)
        }
        .allowsHitTesting(false)
    }

    private func overlay(_ size: CGSize) -> some View {
        let points: [CGPoint] = jarvis.hands.overlayPoints
        return ZStack {
            ForEach(0..<points.count, id: \.self) { (i: Int) in
                fingertip(i, points[i], size)
            }
            reticle
        }
    }

    private func fingertip(_ i: Int, _ p: CGPoint, _ size: CGSize) -> some View {
        let tip: Bool = i % 4 < 2
        let side: CGFloat = tip ? 12 : 7
        let colour: Color = tip ? Holo.cyan : Holo.ice.opacity(0.4)
        let x: CGFloat = p.x * size.width
        let y: CGFloat = p.y * size.height
        return Circle()
            .fill(colour)
            .frame(width: side, height: side)
            .position(x: x, y: y)
            .holoGlow(Holo.cyan, radius: 6)
    }

    @ViewBuilder
    private var reticle: some View {
        if let r = jarvis.scene.reticle {
            reticleMark(at: r)
        }
    }

    private func reticleMark(at r: CGPoint) -> some View {
        let colour: Color = jarvis.scene.reticlePinching ? Holo.amber : Holo.cyan
        return ZStack {
            Circle().strokeBorder(colour, lineWidth: 2).frame(width: 44, height: 44)
            Circle().fill(colour.opacity(0.35)).frame(width: 10, height: 10)
            CornerBrackets(length: 8).stroke(Holo.cyan, lineWidth: 1.5).frame(width: 60, height: 60)
        }
        .position(r)
        .holoGlow(colour, radius: 8)
    }
}

/// Small music mini-player card (also keeps the web player alive in the view hierarchy).
struct MiniPlayer: View {
    @Environment(JarvisController.self) private var jarvis

    var body: some View {
        let playing: Bool = jarvis.music.nowPlaying != nil
        return content
            .padding(playing ? 8 : 0)
            .background(backdrop(playing))
    }

    private func backdrop(_ playing: Bool) -> AnyView {
        playing ? AnyView(Color.clear.holoPanel(corner: 10)) : AnyView(Color.clear)
    }

    private var content: some View {
        HStack(spacing: 10) {
            player
            if let song = jarvis.music.nowPlaying {
                songInfo(song)
                playPauseButton
                nextButton
            }
        }
    }

    /// The web player stays in the window (WebKit needs that for playback) but is
    /// shrunk to a single invisible point while nothing is playing.
    private var player: some View {
        let playing: Bool = jarvis.music.nowPlaying != nil
        return MusicPlayerHost(music: jarvis.music)
            .frame(width: playing ? 96 : 1, height: playing ? 54 : 1)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .opacity(playing ? 1 : 0.01)
            .allowsHitTesting(playing)
    }

    private func songInfo(_ song: String) -> some View {
        let title: String = jarvis.currentLanguage == .korean ? "재생 중" : "Now playing"
        return VStack(alignment: .leading, spacing: 2) {
            HUDLabel(text: title, color: Holo.cyan, size: 8)
            Text(song).font(.system(size: 12, design: .rounded)).foregroundStyle(.white).lineLimit(2)
        }
    }

    private var playPauseButton: some View {
        let icon: String = jarvis.music.isPlaying ? "pause.fill" : "play.fill"
        return Button { () -> Void in
            togglePlay()
        } label: {
            Image(systemName: icon).foregroundStyle(Holo.cyan)
        }
        .buttonStyle(.plain)
    }

    private var nextButton: some View {
        Button { () -> Void in
            nextSong()
        } label: {
            Image(systemName: "forward.fill").foregroundStyle(Holo.cyan)
        }
        .buttonStyle(.plain)
    }

    private func togglePlay() {
        let music: MusicService = jarvis.music
        Task { @MainActor in
            if music.isPlaying { _ = await music.pause() } else { _ = await music.resume() }
        }
    }

    private func nextSong() {
        let music: MusicService = jarvis.music
        Task { @MainActor in
            _ = await music.next()
        }
    }
}
