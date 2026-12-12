import KyoraCore
import SwiftUI
import WebKit
import UIKit
import UniformTypeIdentifiers
import CoreImage.CIFilterBuiltins
import os

/// The local development studio: workspace slots, stacked requests, a terminal, files and a
/// live preview, with links for web products and files to save for everything else.
struct StudioPanel: View {
    @Environment(JarvisController.self) private var jarvis
    @Bindable private var studio = StudioController.shared
    @State private var tab = 0
    @State private var requestText = ""
    @State private var importing = false
    @FocusState private var requestFocused: Bool

    private var korean: Bool { jarvis.currentLanguage == .korean }

    var body: some View {
        panel
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            Task { await studio.importFile(url) }
        }
        .onAppear {
            studio.refresh()
            // CI (`-JarvisKeyboardTest`): focus the request field as a tap would.
            if UserDefaults.standard.bool(forKey: "JarvisKeyboardTest") {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    requestFocused = true
                }
            }
        }
    }

    // Short types (erased parts): Swift Playground compiles the whole app at once on the iPad.
    private var panel: some View {
        PanelContainer(title: korean ? "스튜디오" : "Studio", icon: "hammer", close: { jarvis.showPanel(nil) }) {
            WorkspaceBar(studio: studio, korean: korean)
            tabPicker
            switch tab {
            case 0: requests.erased()
            case 1: StudioTerminal(studio: studio)
            case 2: StudioFiles(studio: studio, korean: korean, openPreview: { tab = 3 })
            default: preview.erased()
            }
        }
        .erased()
    }

    private var tabPicker: some View {
        Picker("", selection: $tab) {
            Text(korean ? "요청" : "Requests").tag(0)
            Text(korean ? "터미널" : "Terminal").tag(1)
            Text(korean ? "파일" : "Files").tag(2)
            Text(korean ? "미리보기" : "Preview").tag(3)
        }
        .pickerStyle(.segmented)
        .erased()
    }

    // MARK: Requests

    // Small named parts: Swift Playground type-checks each expression under a tight memory limit.
    private var requests: some View {
        VStack(alignment: .leading, spacing: 8) {
            requestRow
            actionRow
            deliveryLink
            if let link = studio.shareLink { LinkCard(link: link, korean: korean) }
            RequestList(workspace: studio.active, korean: korean)
        }
    }

    private var requestRow: some View {
        HStack(spacing: 8) {
            requestField
            keyboardButton
            sendButton
        }
    }

    private var requestField: some View {
        TextField(requestPlaceholder, text: $requestText, axis: .vertical)
            .lineLimit(1...4)
            .textFieldStyle(.roundedBorder)
            .accessibilityIdentifier("studio-request")
            .onSubmit { () -> Void in send(requestText) }
            // Kyora's own keyboard types here when the system keyboard does not appear.
            .jarvisKeyboard(id: "studio", text: $requestText, focused: $requestFocused, submit: { (text: String) -> Void in send(text) })
            // A multi-line field takes Return as a new line: here Return sends the request.
            .onChange(of: requestText) { (_: String, value: String) -> Void in
                sendOnReturn(value)
            }
        .erased()
    }

    private func sendOnReturn(_ value: String) {
        if value.contains("\n") { send(value.replacingOccurrences(of: "\n", with: " ")) }
    }

    private var keyboardButton: some View {
        Button { () -> Void in
            showKeyboard()
        } label: {
            Image(systemName: "keyboard").foregroundStyle(Holo.ice.opacity(0.8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(korean ? "쿄라 키보드" : "Kyora keyboard")
    }

    private func showKeyboard() {
        requestFocused = true
        let target: KeyboardTarget = KeyboardTarget(id: "studio", text: $requestText, submit: { (text: String) -> Void in send(text) })
        KeyboardRouter.shared.toggle(for: target)
    }

    private var sendButton: some View {
        let blank: Bool = requestText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return Button { () -> Void in
            send(requestText)
        } label: {
            Image(systemName: "paperplane.fill").foregroundStyle(Holo.cyan)
        }
        .buttonStyle(.plain)
        .disabled(blank)
    }

    private var actionRow: some View {
        HStack(spacing: 8) {
            importButton
            exportMenu
            if studio.busy { ProgressView().controlSize(.small) }
            Spacer(minLength: 0)
        }
        .font(Holo.mono(11))
        .foregroundStyle(Holo.cyan)
        .erased()
    }

    private var importButton: some View {
        Button { () -> Void in
            importing = true
        } label: {
            Label(korean ? "파일 가져오기" : "Import file", systemImage: "square.and.arrow.down")
        }
    }

    private var exportMenu: some View {
        Menu {
            ForEach(["zip", "exe", "app", "html", "sh"], id: \.self) { (format: String) in
                exportItem(format)
            }
        } label: {
            Label(korean ? "파일로 내보내기" : "Export as", systemImage: "shippingbox")
        }
    }

    private func exportItem(_ format: String) -> some View {
        Button(".\(format)") { () -> Void in
            deliver(format)
        }
    }

    private func deliver(_ format: String) {
        let controller: StudioController = studio
        Task { @MainActor in
            await controller.deliver(as: format)
        }
    }

    @ViewBuilder
    private var deliveryLink: some View {
        if let delivery = studio.delivery {
            let title: String = (korean ? "저장 / 보내기: " : "Save / send: ") + delivery.title
            ShareLink(item: delivery.url) {
                Label(title, systemImage: "square.and.arrow.up")
            }
            .font(Holo.mono(11))
            .foregroundStyle(Holo.amber)
        }
    }

    private var requestPlaceholder: String {
        korean ? "만들거나 고칠 것을 말씀하세요 (예: 파란 뱀 게임)" : "Describe what to build or change (e.g. a snake game with a blue snake)"
    }

    private func send(_ typed: String) {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        requestText = ""
        guard !text.isEmpty else { return }
        Log.agent.info("Studio: request typed (\(text.count, privacy: .public) characters)")
        InputDiagnostics.shared.note("Studio request sent (\(text.count) characters)")
        studio.request(text, korean: Hangul.hangulRatio(text) > 0.3)
    }

    // MARK: Preview

    @ViewBuilder
    private var preview: some View {
        if let url = studio.previewURL {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(url.lastPathComponent).font(Holo.mono(10)).foregroundStyle(Holo.ice.opacity(0.7))
                    Spacer()
                    Button { studio.previewReload += 1 } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.plain).foregroundStyle(Holo.cyan)
                }
                StudioWebView(url: url, reload: studio.previewReload)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Holo.cyan.opacity(0.3)).allowsHitTesting(false))
            }
        } else {
            Text(korean ? "아직 미리 볼 웹 결과물이 없습니다. 요청 탭에서 만들어 보세요." : "Nothing to preview yet. Build something from the Requests tab.")
                .font(Holo.mono(11)).foregroundStyle(Holo.ice.opacity(0.6))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - Workspace slots

private struct WorkspaceBar: View {
    @Bindable var studio: StudioController
    let korean: Bool
    @State private var renaming: Workspace?
    @State private var newName = ""
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            chips
            if renaming != nil { renameRow }
        }
    }

    /// Renaming inline (not in an alert: an alert's field gets no keyboard in a Swift Playground
    /// app on iPadOS 27, and Kyora's own keyboard cannot type into an alert).
    private var renameRow: some View {
        HStack(spacing: 8) {
            TextField(korean ? "작업공간 이름" : "Workspace name", text: $newName)
                .textFieldStyle(.roundedBorder)
                .font(Holo.mono(12))
                .onSubmit { finishRename(newName) }
                .jarvisKeyboard(id: "rename", text: $newName, focused: $nameFocused, submit: { name in finishRename(name) })
            Button(korean ? "확인" : "OK") { finishRename(newName) }
                .font(Holo.mono(11, .bold))
            Button(korean ? "취소" : "Cancel") { renaming = nil }
                .font(Holo.mono(11))
        }
        .foregroundStyle(Holo.cyan)
        .onAppear { nameFocused = true }
        .erased()
    }

    private func finishRename(_ name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let ws = renaming, !clean.isEmpty { studio.rename(ws.id, to: clean) }
        renaming = nil
        KeyboardRouter.shared.hide(resign: true)
    }

    // Small named parts: Swift Playground type-checks each expression under a tight memory limit.
    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(studio.workspaces) { (ws: Workspace) in
                    chip(ws)
                }
                addButton
            }
        }
    }

    private var addButton: some View {
        Button { () -> Void in
            studio.newWorkspace()
        } label: {
            Image(systemName: "plus").font(.system(size: 12, weight: .bold))
                .frame(width: 30, height: 26)
                .background(Capsule().strokeBorder(Holo.cyan.opacity(0.5)))
        }
        .buttonStyle(.plain)
        .foregroundStyle(Holo.cyan)
    }

    private func chip(_ ws: Workspace) -> some View {
        let selected: Bool = ws.id == studio.activeID
        let id: String = ws.id
        let tint: Color = selected ? Holo.cyan : Holo.ice
        return Button { () -> Void in
            studio.select(id)
        } label: {
            chipLabel(ws, selected: selected)
        }
        .buttonStyle(.plain)
        .foregroundStyle(tint)
        .contextMenu { chipMenu(ws) }
        .erased()
    }

    private func chipLabel(_ ws: Workspace, selected: Bool) -> some View {
        let pending: Int = ws.pending.count
        let fill: Color = selected ? Holo.cyan.opacity(0.22) : Color.white.opacity(0.05)
        let edge: Color = Holo.cyan.opacity(selected ? 0.8 : 0.25)
        let weight: Font.Weight = selected ? .bold : .medium
        return HStack(spacing: 4) {
            Text(ws.name).lineLimit(1)
            if pending > 0 { Text("\(pending)").foregroundStyle(Holo.amber) }
        }
        .font(Holo.mono(11, weight))
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(fill))
        .overlay(Capsule().strokeBorder(edge))
    }

    @ViewBuilder
    private func chipMenu(_ ws: Workspace) -> some View {
        Button(korean ? "이름 바꾸기" : "Rename") { () -> Void in
            startRename(ws)
        }
        Button(korean ? "삭제" : "Delete", role: .destructive) { () -> Void in
            studio.delete(ws.id)
        }
    }

    private func startRename(_ ws: Workspace) {
        newName = ws.name
        renaming = ws
    }
}

// MARK: - Requests

private struct RequestList: View {
    let workspace: Workspace?
    let korean: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                header
                rows
                emptyHint
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var header: some View {
        if let ws = workspace, let product = ws.product {
            let line: String = "\(product.title) · \(product.kind) · v\(ws.latestVersion)"
            Text(line).font(Holo.mono(11, .bold)).foregroundStyle(Holo.cyan)
        }
    }

    private var rows: some View {
        let requests: [WorkRequest] = Array((workspace?.requests ?? []).reversed())
        return ForEach(requests) { (r: WorkRequest) in
            row(r)
        }
    }

    @ViewBuilder
    private var emptyHint: some View {
        if (workspace?.requests ?? []).isEmpty {
            Text(korean ? "요청을 여러 개 쌓아 두면 순서대로 모두 적용합니다." : "Stack as many requests as you like; they are applied one after another.")
                .font(Holo.mono(10)).foregroundStyle(Holo.ice.opacity(0.55))
        }
    }

    private func row(_ r: WorkRequest) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            rowTitle(r)
            if let summary = r.summary {
                Text(summary).font(Holo.mono(10)).foregroundStyle(Holo.ice.opacity(0.65))
            }
            checkLines(r)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.04)))
        .erased()
    }

    private func rowTitle(_ r: WorkRequest) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: icon(r.status)).foregroundStyle(color(r.status))
            Text(r.text).font(Holo.mono(11)).foregroundStyle(Holo.ice)
        }
    }

    private func checkLines(_ r: WorkRequest) -> some View {
        let checks: [String] = Array(r.checks.prefix(8))
        return ForEach(checks, id: \.self) { (check: String) in
            checkLine(check)
        }
    }

    private func checkLine(_ check: String) -> some View {
        let failed: Bool = check.hasPrefix("✗")
        let tint: Color = failed ? Holo.red : Holo.green.opacity(0.85)
        return Text(check).font(Holo.mono(9)).foregroundStyle(tint)
    }

    private func icon(_ s: WorkRequest.Status) -> String {
        switch s {
        case .queued: return "clock"
        case .running: return "gearshape.2"
        case .done: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .cancelled: return "xmark.circle"
        }
    }

    private func color(_ s: WorkRequest.Status) -> Color {
        switch s {
        case .done: return Holo.green
        case .failed: return Holo.red
        case .running: return Holo.amber
        default: return Holo.ice.opacity(0.7)
        }
    }
}

// MARK: - Link with QR code

private struct LinkCard: View {
    let link: URL
    let korean: Bool

    // Small named parts: Swift Playground type-checks each expression under a tight memory limit.
    var body: some View {
        HStack(spacing: 10) {
            qrCode
            details
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.04)))
    }

    @ViewBuilder
    private var qrCode: some View {
        if let qr = Self.qrImage(link.absoluteString) {
            Image(uiImage: qr).interpolation(.none).resizable().frame(width: 64, height: 64)
                .background(Color.white).clipShape(RoundedRectangle(cornerRadius: 4))
        }
    }

    private var details: some View {
        let hint: String = korean ? "같은 Wi-Fi의 기기에서 열기" : "Open on any device on this Wi-Fi"
        return VStack(alignment: .leading, spacing: 3) {
            Text(hint).font(Holo.mono(10)).foregroundStyle(Holo.ice.opacity(0.7))
            Link(link.absoluteString, destination: link).font(Holo.mono(11, .bold)).foregroundStyle(Holo.cyan)
            copyButton
        }
    }

    private var copyButton: some View {
        let title: String = korean ? "링크 복사" : "Copy link"
        let text: String = link.absoluteString
        return Button { () -> Void in
            UIPasteboard.general.string = text
        } label: {
            Label(title, systemImage: "doc.on.doc")
        }
        .font(Holo.mono(10))
        .foregroundStyle(Holo.amber)
        .buttonStyle(.plain)
    }

    static func qrImage(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 6, y: 6))
        let context = CIContext()
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

// MARK: - Terminal

private struct StudioTerminal: View {
    @Bindable var studio: StudioController
    @State private var command = ""
    @FocusState private var commandFocused: Bool

    var body: some View {
        VStack(spacing: 6) {
            transcript
            prompt
        }
    }

    // Small pieces keep the type checker fast (Swift Playground compiles on the iPad).
    private var transcript: some View {
        ScrollViewReader { (proxy: ScrollViewProxy) in
            transcriptScroll
                .onChange(of: studio.lines.count) { () -> Void in
                    scrollToLast(proxy)
                }
        }
        .erased()
    }

    private var transcriptScroll: some View {
        ScrollView {
            transcriptLines.padding(8)
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.45)))
    }

    private var transcriptLines: some View {
        LazyVStack(alignment: .leading, spacing: 2) {
            ForEach(studio.lines) { (line: StudioController.TerminalLine) in
                TerminalLineView(line: line).id(line.id)
            }
        }
    }

    private func scrollToLast(_ proxy: ScrollViewProxy) {
        guard let last = studio.lines.last else { return }
        proxy.scrollTo(last.id, anchor: .bottom)
    }

    private var prompt: some View {
        HStack(spacing: 6) {
            Text("$").font(Holo.mono(12, .bold)).foregroundStyle(Holo.green)
            commandField
            if studio.busy { ProgressView().controlSize(.small) }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.05)))
    }

    private var commandField: some View {
        TextField("help · ls · inspect game.gba · convert settings.ini json · pack exe", text: $command)
            .font(Holo.mono(12))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .onSubmit { () -> Void in runCommand(command) }
            .jarvisKeyboard(id: "terminal", text: $command, focused: $commandFocused, submit: { (line: String) -> Void in runCommand(line) })
        .erased()
    }

    private func runCommand(_ typed: String) {
        let line = typed
        command = ""
        guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        Task { await studio.run(line) }
    }

    static func color(_ kind: StudioController.TerminalLine.Kind) -> Color {
        switch kind {
        case .input: return Holo.cyan
        case .output: return Holo.ice
        case .error: return Holo.red
        case .info: return Holo.amber
        }
    }
}

private struct TerminalLineView: View {
    let line: StudioController.TerminalLine

    var body: some View {
        Text(line.text)
            .font(Holo.mono(10))
            .foregroundStyle(StudioTerminal.color(line.kind))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Files

private struct StudioFiles: View {
    @Bindable var studio: StudioController
    let korean: Bool
    let openPreview: () -> Void

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                if studio.fileList.isEmpty {
                    Text(korean ? "파일이 없습니다. 가져오거나 만들어 보세요." : "No files yet. Import one or build something.")
                        .font(Holo.mono(10)).foregroundStyle(Holo.ice.opacity(0.6))
                }
                ForEach(studio.fileList, id: \.self) { path in
                    Button { open(path) } label: {
                        HStack {
                            Image(systemName: Self.icon(path)).foregroundStyle(Holo.cyan.opacity(0.8))
                            Text(path).font(Holo.mono(11)).foregroundStyle(Holo.ice)
                            Spacer()
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(6)
        }
    }

    private func open(_ path: String) {
        let lower = path.lowercased()
        if lower.hasSuffix(".html") || lower.hasSuffix(".htm") {
            Task { await studio.run("preview \(StudioController.quote(path))") }
            openPreview()
        } else {
            Task { await studio.run("file \(StudioController.quote(path))") }
        }
    }

    static func icon(_ path: String) -> String {
        let ext = (path as NSString).pathExtension.lowercased()
        switch ext {
        case "html", "htm": return "globe"
        case "js", "ts", "py", "swift", "css", "json": return "chevron.left.forwardslash.chevron.right"
        case "png", "jpg", "jpeg", "gif", "webp": return "photo"
        case "zip", "gz", "tar": return "archivebox"
        case "gba", "gb", "gbc", "nes": return "gamecontroller"
        case "exe", "app", "sh": return "shippingbox"
        default: return "doc"
        }
    }
}

// MARK: - Preview

struct StudioWebView: UIViewRepresentable {
    let url: URL
    let reload: Int

    final class Coordinator {
        var lastURL: URL?
        var lastReload = -1
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.isOpaque = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        guard context.coordinator.lastURL != url || context.coordinator.lastReload != reload else { return }
        context.coordinator.lastURL = url
        context.coordinator.lastReload = reload
        view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
    }
}
