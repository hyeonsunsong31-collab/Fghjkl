import KyoraCore
@preconcurrency import AVFoundation
import SwiftUI
import UIKit

/// Floating window while Kyora looks: the live camera with what it understands, and the shared
/// screen. Controls: flip camera, send the current view to the chat, collapse, stop.
struct VisionWindow: View {
    @Environment(JarvisController.self) private var jarvis

    private var korean: Bool { jarvis.currentLanguage == .korean }

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            if jarvis.vision.isOn { cameraCard }
            if jarvis.screenShare.isSharing { screenCard }
        }
        .frame(width: 270)
    }

    // MARK: Camera

    private var cameraCard: some View {
        let vision = jarvis.vision
        let side: String = vision.usingBackCamera ? (korean ? "후면" : "BACK") : (korean ? "전면" : "FRONT")
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle().fill(Holo.red).frame(width: 7, height: 7)
                HUDLabel(text: (korean ? "비전 · " : "VISION · ") + side, color: Holo.cyan, size: 9)
                Spacer(minLength: 0)
                iconButton("arrow.triangle.2.circlepath.camera") {
                    Task { _ = await jarvis.vision.switchCamera("toggle", handTracking: jarvis.handTrackingEnabled, korean: korean) }
                }
                iconButton("photo.badge.plus") { Task { await jarvis.attachCameraPhoto() } }
                iconButton(vision.windowCollapsed ? "chevron.down" : "chevron.up") { jarvis.vision.windowCollapsed.toggle() }
                iconButton("xmark") { jarvis.vision.stop() }
            }
            if !vision.windowCollapsed {
                CameraPreviewView(back: vision.usingBackCamera)
                    .frame(height: 150)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Holo.cyan.opacity(0.4)).allowsHitTesting(false))
            }
            if !vision.caption.isEmpty {
                Text(vision.caption)
                    .font(Holo.mono(10))
                    .foregroundStyle(Holo.ice.opacity(0.85))
                    .lineLimit(vision.windowCollapsed ? 2 : 4)
            } else if !vision.status.isEmpty {
                Text(vision.status).font(Holo.mono(10)).foregroundStyle(Holo.amber)
            }
        }
        .padding(10)
        .holoPanel()
        .erased()
    }

    // MARK: Screen

    private var screenCard: some View {
        let share = jarvis.screenShare
        let mode: String
        if share.liveCapture {
            mode = korean ? "실시간" : "LIVE"
        } else {
            mode = korean ? "스냅샷" : "SNAPSHOTS"
        }
        let caption: String = share.latest?.sentence(korean: korean) ?? ""
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "rectangle.on.rectangle").foregroundStyle(Holo.amber)
                HUDLabel(text: (korean ? "화면 공유 · " : "SCREEN SHARE · ") + mode, color: Holo.amber, size: 9)
                Spacer(minLength: 0)
                iconButton("stop.fill") { jarvis.screenShare.stop() }
            }
            Text(otherAppsHint(share))
                .font(Holo.mono(9))
                .foregroundStyle(Holo.ice.opacity(0.6))
            if !caption.isEmpty {
                Text(caption).font(Holo.mono(10)).foregroundStyle(Holo.ice.opacity(0.85)).lineLimit(3)
            }
        }
        .padding(10)
        .holoPanel()
        .erased()
    }

    private func otherAppsHint(_ share: ScreenShareService) -> String {
        if share.watchingScreenshots {
            return korean ? "다른 앱: 스크린샷을 찍으면 바로 봅니다" : "Other apps: take a screenshot and I'll look"
        }
        if share.limitedPhotos {
            return korean ? "사진 접근이 제한됨: 전체 접근을 허용해야 스크린샷이 보입니다" : "Photos access is limited: allow full access to show me screenshots"
        }
        return korean ? "다른 앱을 보려면 사진 접근을 허용하세요" : "Allow photo access to show me other apps"
    }

    private func iconButton(_ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Holo.cyan)
                .frame(width: 26, height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.06)))
        }
        .buttonStyle(.plain)
    }
}

/// The live camera picture (the shared camera session), kept upright.
struct CameraPreviewView: UIViewRepresentable {
    /// Changes when the camera switches, so the rotation is recomputed.
    let back: Bool

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer? { layer as? AVCaptureVideoPreviewLayer }
        private var coordinator: AVCaptureDevice.RotationCoordinator?
        private var coordinatedDevice: AVCaptureDevice?

        override func layoutSubviews() {
            super.layoutSubviews()
            updateRotation()
        }

        func updateRotation() {
            guard let layer = previewLayer, let device = CameraHub.shared.device else { return }
            if coordinatedDevice !== device {
                coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: layer)
                coordinatedDevice = device
            }
            guard let coordinator, let connection = layer.connection else { return }
            let angle = coordinator.videoRotationAngleForHorizonLevelPreview
            if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
        }
    }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer?.session = CameraHub.shared.session
        view.previewLayer?.videoGravity = .resizeAspectFill
        view.backgroundColor = .black
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {
        view.updateRotation()
    }
}
