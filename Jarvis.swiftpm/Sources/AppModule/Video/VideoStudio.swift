import KyoraCore
import Foundation
import Observation
import SwiftUI
import UIKit
import Photos
import os

/// The video studio: turns a spoken or typed request into a finished video, keeps the last
/// one ready for changes ("make it longer", "3D로 바꿔줘"), shows progress and a live preview,
/// and keeps every video made in `Documents/Kyora/Videos` (visible in the Files app).
@MainActor
final class VideoStudio {
    static let shared = VideoStudio()

    enum Phase: Equatable {
        case idle, working, done, failed, cancelled
    }

    private(set) var phase: Phase {
        get { access(keyPath: \.phase); return _phase }
        set { withMutation(keyPath: \.phase) { _phase = newValue } }
    }
    private var _phase: Phase = .idle
    private(set) var stage: VideoProduction.Stage {
        get { access(keyPath: \.stage); return _stage }
        set { withMutation(keyPath: \.stage) { _stage = newValue } }
    }
    private var _stage: VideoProduction.Stage = .pictures
    /// 0…1 over the whole job.
    private(set) var progress: Double {
        get { access(keyPath: \.progress); return _progress }
        set { withMutation(keyPath: \.progress) { _progress = newValue } }
    }
    private var _progress: Double = 0
    private(set) var preview: UIImage? {
        get { access(keyPath: \.preview); return _preview }
        set { withMutation(keyPath: \.preview) { _preview = newValue } }
    }
    private var _preview: UIImage?
    private(set) var brief: VideoBrief? {
        get { access(keyPath: \.brief); return _brief }
        set { withMutation(keyPath: \.brief) { _brief = newValue } }
    }
    private var _brief: VideoBrief?
    private(set) var plan: VideoPlan? {
        get { access(keyPath: \.plan); return _plan }
        set { withMutation(keyPath: \.plan) { _plan = newValue } }
    }
    private var _plan: VideoPlan?
    private(set) var storyboard: [String] {
        get { access(keyPath: \.storyboard); return _storyboard }
        set { withMutation(keyPath: \.storyboard) { _storyboard = newValue } }
    }
    private var _storyboard: [String] = []
    private(set) var current: VideoResult? {
        get { access(keyPath: \.current); return _current }
        set { withMutation(keyPath: \.current) { _current = newValue } }
    }
    private var _current: VideoResult?
    private(set) var history: [VideoResult] {
        get { access(keyPath: \.history); return _history }
        set { withMutation(keyPath: \.history) { _history = newValue } }
    }
    private var _history: [VideoResult] = []
    private(set) var message: String {
        get { access(keyPath: \.message); return _message }
        set { withMutation(keyPath: \.message) { _message = newValue } }
    }
    private var _message: String = ""
    private(set) var korean: Bool {
        get { access(keyPath: \.korean); return _korean }
        set { withMutation(keyPath: \.korean) { _korean = newValue } }
    }
    private var _korean: Bool = false
    private(set) var estimate: Double {
        get { access(keyPath: \.estimate); return _estimate }
        set { withMutation(keyPath: \.estimate) { _estimate = newValue } }
    }
    private var _estimate: Double = 0
    private(set) var startedAt: Date? {
        get { access(keyPath: \.startedAt); return _startedAt }
        set { withMutation(keyPath: \.startedAt) { _startedAt = newValue } }
    }
    private var _startedAt: Date?

    /// Finished (result) or failed (nil): the sentence for the conversation, and whether to speak it.
    var onFinished: ((VideoResult?, String) -> Void)?
    private var task: Task<Void, Never>?
    private var photoSource: Bool = false
    /// Each job's number: a replaced job's late messages are ignored.
    private var jobID: Int = 0

    var isWorking: Bool { phase == .working }
    /// A video exists (or is being made) that changes can apply to.
    var hasVideo: Bool { brief != nil }
    /// When a video was last started, finished or chosen.
    private var lastActivity: Date?

    /// Whether a sentence without the word "video" may change the last video: while one is
    /// being made, with the studio open, or within half an hour of the last one.
    func acceptsEdits(panelOpen: Bool) -> Bool {
        guard brief != nil else { return false }
        if panelOpen || isWorking { return true }
        guard let t = lastActivity else { return false }
        let limit: TimeInterval = 30 * 60
        return Date().timeIntervalSince(t) < limit
    }

    init() {
        loadHistory()
    }

    // MARK: Requests

    /// A new video from a request; returns what Kyora says straight away.
    @discardableResult
    func make(_ request: String, korean: Bool, style: VideoBrief.Style? = nil, source: VideoBrief.Source? = nil) -> String {
        var b = VideoBrief.parse(request)
        b.korean = korean
        // Choices made in the studio panel count as stated, unless the words say otherwise.
        if let style, !b.stated.contains("style") {
            b.style = style
            b.stated.insert("style")
        }
        if let source, !b.stated.contains("source") {
            b.source = source
            b.stated.insert("source")
        }
        return start(b, refining: false)
    }

    /// The last video changed as asked (a new one when there is none).
    @discardableResult
    func refine(_ request: String, korean: Bool) -> String {
        guard let old = brief else { return make(request, korean: korean) }
        var edit = VideoBrief.parse(request)
        edit.korean = korean
        var b: VideoBrief = old.applying(edit)
        b.korean = korean
        return start(b, refining: true)
    }

    /// The same video in another style.
    func restyle(_ style: VideoBrief.Style) {
        guard var b = brief else { return }
        b.style = style
        b.stated.insert("style")
        _ = start(b, refining: true)
    }

    func cancel() {
        task?.cancel()
    }

    private func start(_ b: VideoBrief, refining: Bool) -> String {
        task?.cancel()
        let p: VideoPlan = VideoPlanner.plan(b)
        brief = b
        plan = p
        korean = b.korean
        storyboard = p.storyboard(korean: b.korean)
        phase = .working
        stage = .pictures
        progress = 0
        preview = nil
        message = ""
        photoSource = b.source != .procedural
        lastActivity = Date()
        estimate = VideoAssembly.estimatedSeconds(p, gpu3D: VideoProduction.gpuAvailable, photos: photoSource)
        startedAt = Date()
        let production = VideoProduction(plan: p, brief: b)
        let title: String = p.title
        jobID += 1
        let job: Int = jobID
        Log.tools.info("Video: start style=\(p.style.rawValue, privacy: .public) \(p.width, privacy: .public)x\(p.height, privacy: .public) \(p.frameCount, privacy: .public) frames source=\(b.source.rawValue, privacy: .public)")
        // The studio is one for the whole app: its jobs report to `shared`, checking their number.
        task = Task.detached(priority: .userInitiated) {
            do {
                let result: VideoResult = try await production.run { stage, fraction, image in
                    Task { @MainActor in VideoStudio.shared.progressed(job, stage, fraction, image) }
                }
                await MainActor.run { VideoStudio.shared.ended(job, result: result, error: nil, cancelled: false, title: title) }
            } catch is CancellationError {
                await MainActor.run { VideoStudio.shared.ended(job, result: nil, error: nil, cancelled: true, title: title) }
            } catch {
                let reason: String = error.localizedDescription
                await MainActor.run { VideoStudio.shared.ended(job, result: nil, error: reason, cancelled: false, title: title) }
            }
        }
        return announcement(p, brief: b, refining: refining)
    }

    // MARK: Progress

    private func progressed(_ job: Int, _ s: VideoProduction.Stage, _ fraction: Double, _ image: CGImage?) {
        guard job == jobID else { return }
        update(s, fraction, image)
    }

    private func ended(_ job: Int, result: VideoResult?, error: String?, cancelled: Bool, title: String) {
        guard job == jobID else { return }
        if let r = result {
            finished(r)
        } else if cancelled {
            stopped(title)
        } else {
            failed(error ?? "unknown")
        }
    }

    private func update(_ s: VideoProduction.Stage, _ fraction: Double, _ image: CGImage?) {
        guard phase == .working else { return }
        stage = s
        let pictures: Double = photoSource ? 0.12 : 0
        let sound: Double = 0.08
        let frames: Double = 1 - pictures - sound - 0.04
        switch s {
        case .pictures: progress = pictures * fraction
        case .sound: progress = pictures + sound * fraction
        case .frames: progress = pictures + sound + frames * fraction
        case .finishing, .checking: progress = Swift.max(progress, 0.96 + 0.04 * fraction)
        }
        if let image { preview = UIImage(cgImage: image) }
    }

    private func finished(_ result: VideoResult) {
        phase = .done
        progress = 1
        lastActivity = Date()
        current = result
        history.removeAll { $0.fileName == result.fileName }
        history.insert(result, at: 0)
        if let thumb = UIImage(contentsOfFile: result.thumbnailURL.path) { preview = thumb }
        message = result.report
        let seconds: String = String(format: "%.0f", result.seconds)
        let style: String = korean ? result.style.koreanName : result.style.englishName
        let took: String = String(format: "%.0f", result.renderSeconds)
        let sentence: String = korean
            ? "영상 「\(result.title)」을(를) 완성했습니다. \(seconds)초, \(result.width)×\(result.height), \(style)입니다 (제작 \(took)초). \(result.report)"
            : "Your video “\(result.title)” is ready, sir: \(seconds) seconds, \(result.width)×\(result.height), \(style), made in \(took) s. \(result.report)"
        Log.tools.info("Video: done \(result.fileName, privacy: .public) renderer=\(result.renderer, privacy: .public) score=\(result.score, privacy: .public) passed=\(result.passed, privacy: .public) \(took, privacy: .public)s")
        onFinished?(result, sentence)
    }

    private func failed(_ reason: String) {
        phase = .failed
        message = reason
        Log.tools.error("Video: failed: \(reason, privacy: .public)")
        let sentence: String = korean ? "죄송합니다. 영상을 만들지 못했습니다: \(reason)" : "I'm afraid the video could not be made, sir: \(reason)"
        onFinished?(nil, sentence)
    }

    private func stopped(_ title: String) {
        guard phase == .working else { return }
        phase = .cancelled
        message = korean ? "영상 제작을 멈췄습니다." : "Stopped."
    }

    // MARK: What Kyora says

    private func announcement(_ p: VideoPlan, brief b: VideoBrief, refining: Bool) -> String {
        let ko: Bool = b.korean
        let seconds: String = String(format: "%.0f", p.duration)
        let style: String = ko ? p.style.koreanName : p.style.englishName
        let time: String = TimeEstimator.phrase(estimate, language: ko ? .korean : .english)
        var source: String = ""
        if b.source == .internet {
            source = ko ? " 무료 공개 사진을 찾아 쓰고, 출처는 끝에 표시하겠습니다." : " I'll use free public photographs and credit them at the end."
        } else if b.source == .generated {
            source = ko ? " 그림은 기기에서 직접 생성하겠습니다." : " The pictures will be generated on the device."
        }
        if refining {
            return ko ? "말씀하신 대로 바꿔서 \(style) 영상 \(seconds)초 분량으로 다시 만들겠습니다.\(source) \(time)"
                      : "Very good, sir. I'm remaking it as a \(seconds)-second \(style) video.\(source) \(time)"
        }
        return ko ? "알겠습니다. 「\(p.title)」, \(style) 영상 \(seconds)초 분량으로 만들겠습니다.\(source) \(time)"
                  : "Certainly, sir. “\(p.title)”: a \(seconds)-second \(style) video.\(source) \(time)"
    }

    // MARK: Library

    func loadHistory() {
        let folder: URL = JarvisPaths.videos
        let files: [URL] = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var found: [VideoResult] = []
        let decoder = JSONDecoder()
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file), let r = try? decoder.decode(VideoResult.self, from: data) else { continue }
            if FileManager.default.fileExists(atPath: r.url.path) { found.append(r) }
        }
        history = found.sorted { $0.created > $1.created }
        if current == nil { current = history.first }
        // "Make it longer" after a restart still means the last video.
        if brief == nil, let last = history.first?.brief {
            brief = last
            korean = last.korean
        }
    }

    func delete(_ r: VideoResult) {
        for url in [r.url, r.thumbnailURL, r.noteURL] { try? FileManager.default.removeItem(at: url) }
        if let s = r.subtitlesURL { try? FileManager.default.removeItem(at: s) }
        history.removeAll { $0.id == r.id }
        if current?.id == r.id { current = history.first }
    }

    func select(_ r: VideoResult) {
        current = r
        lastActivity = Date()
        // Changes now apply to the video chosen.
        if !isWorking, let b = r.brief {
            brief = b
            korean = b.korean
            storyboard = VideoPlanner.plan(b).storyboard(korean: b.korean)
        }
        if let thumb = UIImage(contentsOfFile: r.thumbnailURL.path) { preview = thumb }
    }

    /// Saves a video to the photo library. Returns a sentence to show.
    func saveToPhotos(_ r: VideoResult) async -> String {
        let status: PHAuthorizationStatus = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        switch status {
        case .authorized, .limited:
            break
        default:
            return korean ? "사진 보관함 접근이 허용되지 않았습니다. 설정에서 허용해 주십시오." : "Photo library access was not allowed, sir. You can allow it in Settings."
        }
        let url: URL = r.url
        do {
            try await PHPhotoLibrary.shared().performChanges {
                _ = PHAssetCreationRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }
            return korean ? "사진 보관함에 저장했습니다." : "Saved to your photos, sir."
        } catch {
            return korean ? "저장하지 못했습니다: \(error.localizedDescription)" : "It couldn't be saved: \(error.localizedDescription)"
        }
    }

    // MARK: Observation (written out instead of the @Observable macro, which made the
    // compiler expand every property: too slow for Swift Playground on the iPad)
    private let _observationRegistrar = ObservationRegistrar()
    nonisolated func access<Member>(keyPath: KeyPath<VideoStudio, Member>) {
        _observationRegistrar.access(self, keyPath: keyPath)
    }
    nonisolated func withMutation<Member, MutationResult>(keyPath: KeyPath<VideoStudio, Member>, _ mutation: () throws -> MutationResult) rethrows -> MutationResult {
        try _observationRegistrar.withMutation(of: self, keyPath: keyPath, mutation)
    }
}

extension VideoStudio: Observation.Observable {}
