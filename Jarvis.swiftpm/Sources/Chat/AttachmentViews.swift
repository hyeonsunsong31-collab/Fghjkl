import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers

/// Files waiting in the input bar, sent with the next message (tap × to remove).
struct AttachmentChips: View {
    @Environment(JarvisController.self) private var jarvis

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(jarvis.attachments) { item in
                    chip(item)
                }
            }
        }
    }

    private func chip(_ item: ChatAttachment) -> some View {
        let reading: Bool = item.state == .reading
        let detail: String = item.content?.summary ?? item.sizeText
        return HStack(spacing: 6) {
            Image(systemName: Self.icon(item))
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Holo.green)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).font(Holo.mono(10, .bold)).lineLimit(1)
                Text(detail).font(Holo.mono(8)).lineLimit(1).opacity(0.7)
            }
            if reading { ProgressView().controlSize(.mini).tint(Holo.green) }
            Button { jarvis.removeAttachment(item.id) } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 13))
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(Holo.ice)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Capsule().fill(Holo.green.opacity(0.12)))
        .overlay(Capsule().strokeBorder(Holo.green.opacity(0.5)).allowsHitTesting(false))
        .frame(maxWidth: 240)
    }

    static func icon(_ item: ChatAttachment) -> String {
        switch item.category {
        case .image: return "photo"
        case .video: return "film"
        case .audio: return "waveform"
        case .document: return "doc.richtext"
        case .text: return "doc.text"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .data: return "tablecells"
        case .archive: return "archivebox"
        case .executable: return "app.badge"
        case .rom: return "gamecontroller"
        case .model3D: return "cube"
        default: return "doc"
        }
    }
}

/// Getting files into Jarvis: drops from other apps, the photo picker and the pasteboard.
enum AttachmentDrop {
    /// Dropped files are copied into the inbox (the originals vanish when the drop ends).
    static func load(_ providers: [NSItemProvider], completion: @escaping @MainActor ([URL]) -> Void) {
        for provider in providers {
            let type: String = provider.registeredTypeIdentifiers.first ?? UTType.data.identifier
            let suggested: String? = provider.suggestedName
            provider.loadFileRepresentation(forTypeIdentifier: type) { @Sendable url, _ in
                guard let url else { return }
                var name = url.lastPathComponent
                if (name as NSString).pathExtension.isEmpty, let s = suggested { name = s }
                let target = Inbox.newFolder().appendingPathComponent(name)
                guard (try? FileManager.default.copyItem(at: url, to: target)) != nil else { return }
                Task { @MainActor in completion([target]) }
            }
        }
    }

    /// Photos and videos from the picker, saved into the inbox.
    static func loadPhotos(_ items: [PhotosPickerItem], completion: @MainActor ([URL]) -> Void) async {
        var urls: [URL] = []
        let stamp = Int(Date().timeIntervalSince1970)
        for (i, item) in items.enumerated() {
            guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
            let type: UTType? = item.supportedContentTypes.first
            let isVideo: Bool = type?.conforms(to: .movie) ?? false
            let ext: String = type?.preferredFilenameExtension ?? (isVideo ? "mov" : "jpg")
            let name = (isVideo ? "video" : "photo") + "-\(stamp)-\(i + 1).\(ext)"
            let url = Inbox.newFolder().appendingPathComponent(name)
            if (try? data.write(to: url)) != nil { urls.append(url) }
        }
        await completion(urls)
    }

    /// Pictures and files on the pasteboard become attachments; text goes into the field.
    @MainActor
    static func paste(into jarvis: JarvisController, draft: Binding<String>) {
        let board = UIPasteboard.general
        if board.hasImages, let images = board.images, !images.isEmpty {
            for (i, image) in images.prefix(10).enumerated() { jarvis.attach(image: image, name: "pasted-\(i + 1)") }
            return
        }
        if board.hasURLs, let urls = board.urls {
            let files = urls.filter { $0.isFileURL }
            if !files.isEmpty {
                jarvis.attach(urls: files)
                return
            }
            draft.wrappedValue += urls.map(\.absoluteString).joined(separator: " ")
            return
        }
        if let text = board.string { draft.wrappedValue += text }
    }
}
