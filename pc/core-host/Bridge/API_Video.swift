import Foundation

// MARK: - The video studio (Video/VideoStudio.swift, VideoProduction.swift, VideoCompositor.swift's decisions)
//
// Everything the original made with the Core stays in the Core: the brief read from the request, the
// plan and its storyboard, every frame of the 2D cartoon, pixel-art and CPU-3D styles, where text sits
// and how it breaks, the photographs' slow drift and their credits, the whole soundtrack, the quality
// check and the subtitles. The app draws what each frame describes (a Chromium canvas where the iPad
// used Core Graphics), encodes it (WebCodecs H.264: the RTX's NVENC through Media Foundation) and
// muxes the sound (FFmpeg). Briefs and plans travel as JSON text the app never takes apart: their
// seeds are 64-bit, more than a JavaScript number holds exactly.

extension HostState {
    // MARK: Brief and plan

    struct VideoPrepareParams: Codable {
        /// "make" (a new request), "refine" (the last brief changed by the request), "restyle" (the last
        /// brief in `style`), "plan" (the brief as it is: a video chosen from the library).
        var mode: String
        var request: String?
        var korean: Bool?
        /// The last video's brief (refine, restyle, plan).
        var brief: String?
        /// The studio panel's choices (make), or the new look (restyle).
        var style: String?
        var source: String?
        /// Whether the 3D styles render on the GPU (for the time estimate).
        var gpu3D: Bool?
        /// The picture height when the request names none (the iPad's 720; 1080 on a PC with an NVIDIA GPU).
        var defaultHeight: Int?
    }

    struct VideoShotDTO: Codable {
        var start: Double
        var duration: Double
        var setting: String
        var timeOfDay: String
        var weather: String
        var kinds: [String]
        var action: String
        var summary: String
        var summaryKorean: String
    }

    struct VideoPrepared: Codable {
        var brief: String
        var plan: String
        var request: String
        var korean: Bool
        var style: String
        var source: String
        var topic: String
        var title: String
        var width: Int
        var height: Int
        var fps: Int
        var duration: Double
        var frameCount: Int
        var storyboard: [String]
        var shots: [VideoShotDTO]
        /// VideoAssembly.estimatedSeconds for this device class.
        var estimate: Double
        /// The moments the quality check looks at (VideoQuality.sampleTimes, 12 at most).
        var sampleTimes: [Double]
        var narration: [TimedText]
        var srt: String
    }

    /// Briefs and plans as text, keys sorted: the same brief always reads the same.
    static func videoJSON<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    static func videoBrief(_ text: String) throws -> VideoBrief {
        do { return try JSONDecoder().decode(VideoBrief.self, from: Data(text.utf8)) } catch {
            throw RPCError.invalid("bad video brief: \(error)")
        }
    }

    static func videoPlan(_ text: String) throws -> VideoPlan {
        do { return try JSONDecoder().decode(VideoPlan.self, from: Data(text.utf8)) } catch {
            throw RPCError.invalid("bad video plan: \(error)")
        }
    }

    /// VideoStudio.make / refine / restyle, up to the plan (`start` before the job runs).
    static func prepareVideo(_ p: VideoPrepareParams) throws -> VideoPrepared {
        let korean: Bool = p.korean ?? false
        var b: VideoBrief
        let old: VideoBrief? = try p.brief.map { try videoBrief($0) }
        switch p.mode {
        case "refine":
            if let old {
                var edit: VideoBrief = VideoBrief.parse(p.request ?? "")
                edit.korean = korean
                b = old.applying(edit)
                b.korean = korean
            } else {
                b = makeBrief(p, korean: korean)
            }
        case "restyle":
            guard var last = old, let s = p.style.flatMap(VideoBrief.Style.init(rawValue:)) else { throw RPCError.invalid("restyle needs a brief and a style") }
            last.style = s
            last.stated.insert("style")
            b = last
        case "plan":
            guard let last = old else { throw RPCError.invalid("plan needs a brief") }
            b = last
        default:
            b = makeBrief(p, korean: korean)
        }
        let plan: VideoPlan = VideoPlanner.plan(b)
        let shots: [VideoShotDTO] = plan.shots.map { s in
            VideoShotDTO(start: s.start, duration: s.duration, setting: s.setting, timeOfDay: s.timeOfDay, weather: s.weather,
                         kinds: s.actors.map { $0.kind }, action: s.actors.first?.action ?? "", summary: s.summary, summaryKorean: s.summaryKorean)
        }
        return VideoPrepared(brief: try videoJSON(b), plan: try videoJSON(plan), request: b.request, korean: b.korean, style: plan.style.rawValue,
                             source: b.source.rawValue, topic: b.topic, title: plan.title, width: plan.width, height: plan.height, fps: plan.fps,
                             duration: plan.duration, frameCount: plan.frameCount, storyboard: plan.storyboard(korean: b.korean), shots: shots,
                             estimate: VideoAssembly.estimatedSeconds(plan, gpu3D: p.gpu3D ?? false, photos: b.source != .procedural),
                             sampleTimes: VideoQuality.sampleTimes(plan, maxCount: 12), narration: plan.narration, srt: plan.srt())
    }

    /// VideoStudio.make: the request read, with the panel's choices where the words leave them open.
    private static func makeBrief(_ p: VideoPrepareParams, korean: Bool) -> VideoBrief {
        var b: VideoBrief = VideoBrief.parse(p.request ?? "")
        b.korean = korean
        // The PC's own default size where the words name none (a new video only: changes keep the last one's).
        if let h = p.defaultHeight, [480, 720, 1080, 2160].contains(h), !b.stated.contains("height") {
            b.height = h
        }
        // Choices made in the studio panel count as stated, unless the words say otherwise.
        if let style = p.style.flatMap(VideoBrief.Style.init(rawValue:)), !b.stated.contains("style") {
            b.style = style
            b.stated.insert("style")
        }
        if let source = p.source.flatMap(VideoBrief.Source.init(rawValue:)), !b.stated.contains("source") {
            b.source = source
            b.stated.insert("source")
        }
        return b
    }

    // MARK: Frames

    /// One video's picture source in one process: the plan and the renderer for its style. Frames of
    /// a session render one at a time (the renderers keep caches); sessions in other processes (the
    /// app runs a few) render other stretches of the same video at once.
    final class VideoSession: @unchecked Sendable {
        enum Mode: String { case flat, pixel, soft, photo, gpu }
        let plan: VideoPlan
        let mode: Mode
        let flat: FlatRenderer?
        let pixel: PixelRenderer?
        let soft: SoftVideoRenderer?
        /// The 3D styles on the GPU: the set, rigs and sprites the page draws with three.js.
        let gpu: Video3DState?
        /// Photo mode: the size of each shot's picture (shot index → pixels).
        let pictures: [Int: (width: Double, height: Double)]
        let lock = NSLock()

        init(plan: VideoPlan, mode: Mode, pictures: [Int: (width: Double, height: Double)]) {
            self.plan = plan
            self.mode = mode
            self.pictures = pictures
            gpu = mode == .gpu ? Video3DState(plan: plan) : nil
            switch mode {
            case .flat:
                flat = FlatRenderer(plan: plan, width: plan.width, height: plan.height)
                pixel = nil
                soft = nil
            case .pixel:
                flat = nil
                pixel = PixelRenderer(plan: plan)
                soft = nil
            case .soft:
                let size = VideoAssembly.softRenderSize(width: plan.width, height: plan.height)
                flat = nil
                pixel = nil
                soft = SoftVideoRenderer(plan: plan, width: size.width, height: size.height, style: plan.style)
            case .photo, .gpu:
                flat = nil
                pixel = nil
                soft = nil
            }
        }

        /// The size of the pictures this session hands out (flat ops are in frame pixels).
        var pictureSize: (width: Int, height: Int) {
            if let p = pixel { return (p.width, p.height) }
            if let s = soft { return (s.width, s.height) }
            return (plan.width, plan.height)
        }
    }

    struct VideoPictureDTO: Codable { var shot: Int; var width: Double; var height: Double }
    struct VideoSessionParams: Codable { var plan: String; var mode: String; var pictures: [VideoPictureDTO]? }
    struct VideoSessionResult: Codable { var h: String; var pictureWidth: Int; var pictureHeight: Int; var frameCount: Int }
    struct VideoFramesParams: Codable { var h: String; var from: Int; var count: Int }

    struct VideoBoxDTO: Codable {
        var x: Double; var y: Double; var width: Double; var height: Double; var fontSize: Double
        var bold: Bool; var alignment: Double; var backdrop: Bool; var outline: Bool; var shadow: Bool; var maxLines: Int
    }
    struct VideoOverlayDTO: Codable { var kind: String; var opacity: Double; var lines: [String]; var box: VideoBoxDTO }
    struct VideoCropDTO: Codable { var shot: Int; var x: Double; var y: Double; var width: Double; var height: Double }
    struct VideoFrameDTO: Codable {
        var index: Int
        var time: Double
        var shot: Int
        var local: Double
        var fade: Double
        var fadeWhite: Bool
        /// Titles, captions, subtitles and credits: placed and broken into lines (VideoAssembly).
        var overlays: [VideoOverlayDTO]
        /// The flat style's drawing operations (`flatWords`), or the pixel / CPU-3D picture as RGBA.
        var picture: Blob?
        /// Photo mode: the part of a shot's picture on screen.
        var crop: VideoCropDTO?
        /// The 3D styles on the GPU: what three.js draws and the compositor adds.
        var gpu: GpuFrameDTO?
    }
    struct VideoFramesResult: Codable { var frames: [VideoFrameDTO] }

    /// The flat style's operations as 32-bit words (little endian, the app reads them in place):
    ///   [op count] then per op: [kind | paint << 8 | closed << 16] [width] [paint: rgba (solid);
    ///   rgba, rgba, x0, y0, x1, y1 (linear); rgba, rgba, cx, cy, r (radial)] [contour count]
    ///   and per contour [point count] x, y, x, y…  (floats as IEEE 754 single precision).
    static func flatWords(_ ops: [FlatOp]) -> [UInt32] {
        var w: [UInt32] = []
        w.reserveCapacity(1 + ops.count * 32)
        w.append(UInt32(ops.count))
        for op in ops {
            var paint: UInt32 = 0
            switch op.paint {
            case .solid: paint = 0
            case .linear: paint = 1
            case .radial: paint = 2
            }
            w.append((op.kind == .fill ? 0 : 1) | (paint << 8) | ((op.closed ? 1 : 0) << 16))
            w.append(Float(op.width).bitPattern)
            switch op.paint {
            case .solid(let c):
                appendColor(&w, c)
            case .linear(let a, let b, let p0, let p1):
                appendColor(&w, a)
                appendColor(&w, b)
                w.append(Float(p0.x).bitPattern); w.append(Float(p0.y).bitPattern)
                w.append(Float(p1.x).bitPattern); w.append(Float(p1.y).bitPattern)
            case .radial(let a, let b, let c, let r):
                appendColor(&w, a)
                appendColor(&w, b)
                w.append(Float(c.x).bitPattern); w.append(Float(c.y).bitPattern); w.append(Float(r).bitPattern)
            }
            w.append(UInt32(op.contours.count))
            for contour in op.contours {
                w.append(UInt32(contour.count))
                for p in contour {
                    w.append(Float(p.x).bitPattern)
                    w.append(Float(p.y).bitPattern)
                }
            }
        }
        return w
    }

    private static func appendColor(_ w: inout [UInt32], _ c: VColor) {
        w.append(Float(c.r).bitPattern); w.append(Float(c.g).bitPattern); w.append(Float(c.b).bitPattern); w.append(Float(c.a).bitPattern)
    }

    /// VideoProduction.drawPicture: the shot's picture drifting slowly (or the nearest shot's).
    static func photoCrop(_ s: VideoSession, _ frame: VideoFrame) -> VideoCropDTO? {
        var chosen: Int? = s.pictures[frame.shotIndex] != nil ? frame.shotIndex : nil
        if chosen == nil {
            var best: Int = Int.max
            for i in s.pictures.keys.sorted() where Swift.abs(i - frame.shotIndex) < best {
                best = Swift.abs(i - frame.shotIndex)
                chosen = i
            }
        }
        guard let i = chosen, let picture = s.pictures[i] else { return nil }
        let duration: Double = Swift.max(frame.shot.duration, 0.1)
        let crop = VideoAssembly.kenBurns(imageWidth: picture.width, imageHeight: picture.height,
                                          frameWidth: Double(s.plan.width), frameHeight: Double(s.plan.height),
                                          progress: frame.local / duration, seed: s.plan.seed &+ UInt64(frame.shotIndex * 7919))
        return VideoCropDTO(shot: i, x: crop.x, y: crop.y, width: crop.width, height: crop.height)
    }

    static func videoFrame(_ s: VideoSession, index: Int) -> VideoFrameDTO {
        let plan: VideoPlan = s.plan
        let t: Double = Double(index) / Double(plan.fps)
        let frame: VideoFrame = VideoFrame.make(plan, at: t)
        let overlays: [VideoOverlayDTO] = frame.overlays.compactMap { item in
            guard item.opacity > 0.01 else { return nil }
            let box: VideoAssembly.TextBox = VideoAssembly.layout(item.overlay.kind, width: plan.width, height: plan.height)
            let lines: [String] = VideoAssembly.wrap(item.overlay.text, box: box)
            return VideoOverlayDTO(kind: item.overlay.kind.rawValue, opacity: item.opacity, lines: lines,
                                   box: VideoBoxDTO(x: box.x, y: box.y, width: box.width, height: box.height, fontSize: box.fontSize, bold: box.bold,
                                                    alignment: box.alignment, backdrop: box.backdrop, outline: box.outline, shadow: box.shadow,
                                                    maxLines: box.maxLines))
        }
        var picture: Blob? = nil
        var crop: VideoCropDTO? = nil
        var gpu: GpuFrameDTO? = nil
        switch s.mode {
        case .flat:
            if let f = s.flat { picture = Blob(uint32s: flatWords(f.render(frame).ops)) }
        case .pixel:
            if let p = s.pixel { picture = Blob(p.render(frame).rgba) }
        case .soft:
            if let r = s.soft { picture = Blob(r.render(frame).rgba) }
        case .photo:
            crop = photoCrop(s, frame)
        case .gpu:
            gpu = s.gpu?.frame(frame, width: plan.width, height: plan.height)
        }
        return VideoFrameDTO(index: index, time: t, shot: frame.shotIndex, local: frame.local, fade: frame.fade, fadeWhite: frame.fadeWhite,
                             overlays: overlays, picture: picture, crop: crop, gpu: gpu)
    }

    // MARK: Sound

    struct VideoLineDTO: Codable { var start: Double; var sampleRate: Double; var samples: Blob }
    struct VideoSoundParams: Codable { var plan: String; var lines: [VideoLineDTO]; var wav: String }
    struct AudioStatsDTO: Codable {
        var duration: Double; var peak: Double; var rms: Double; var silentFraction: Double; var clipped: Int; var finite: Bool
        init(_ s: AudioStats) {
            duration = s.duration; peak = s.peak; rms = s.rms; silentFraction = s.silentFraction; clipped = s.clipped; finite = s.finite
        }
        var stats: AudioStats {
            AudioStats(duration: duration, peak: peak, rms: rms, silentFraction: silentFraction, clipped: clipped, finite: finite)
        }
    }
    struct VideoSoundResult: Codable { var stats: AudioStatsDTO; var hasSound: Bool; var sampleRate: Int; var frames: Int; var lines: Int }

    /// VideoNarrator.resample: linear interpolation (speech only needs this much).
    static func resampleLine(_ samples: [Float], from source: Double, to target: Double) -> [Float] {
        guard source > 0, target > 0, !samples.isEmpty else { return samples }
        if Swift.abs(source - target) < 0.5 { return samples }
        let ratio: Double = source / target
        let count: Int = Int(Double(samples.count) / ratio)
        var out = [Float](repeating: 0, count: count)
        let last: Int = samples.count - 1
        var i: Int = 0
        while i < count {
            let p: Double = Double(i) * ratio
            let k: Int = Swift.min(Int(p), last)
            let f: Float = Float(p - Double(k))
            let a: Float = samples[k]
            let b: Float = samples[Swift.min(k + 1, last)]
            out[i] = a + (b - a) * f
            i += 1
        }
        return out
    }

    /// VideoProduction.run's sound stage: music, effects and ambience written for the plan, the music
    /// ducked under the narration recorded on the PC, the narration mixed in (centred, a little louder
    /// than the music), the master stage, and the file FFmpeg muxes (16-bit stereo WAV).
    static func videoSound(_ p: VideoSoundParams) throws -> VideoSoundResult {
        let plan: VideoPlan = try videoPlan(p.plan)
        let rate: Int = VideoSoundtrack.defaultSampleRate
        var lines: [(start: Double, samples: [Float], seconds: Double)] = []
        for line in p.lines {
            let samples: [Float] = resampleLine(line.samples.floats, from: line.sampleRate, to: Double(rate))
            if samples.isEmpty { continue }
            lines.append((line.start, samples, Double(samples.count) / Double(rate)))
        }
        let speech: [ClosedRange<Double>]? = lines.isEmpty ? nil : lines.map { $0.start...($0.start + Swift.max($0.seconds, 0.1)) }
        var mix: VideoSoundtrack.Result = VideoSoundtrack.render(plan, speech: speech)
        if !lines.isEmpty {
            for line in lines {
                mix.audio.add(line.samples, at: Int(line.start * Double(mix.audio.sampleRate)), gain: 0.9, pan: 0)
            }
            VideoSoundtrack.finish(&mix.audio)
            mix.stats = VideoSoundtrack.stats(mix.audio)
        }
        try wavData(mix.audio).write(to: URL(fileURLWithPath: p.wav), options: .atomic)
        return VideoSoundResult(stats: AudioStatsDTO(mix.stats), hasSound: mix.stats.peak > 0.001, sampleRate: mix.audio.sampleRate,
                                frames: mix.audio.frames, lines: lines.count)
    }

    static func wavData(_ a: AudioBuffer) -> Data {
        let frames: Int = a.frames
        let dataBytes: Int = frames * 4
        var d = Data(capacity: 44 + dataBytes)
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + dataBytes)); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(2)
        u32(UInt32(a.sampleRate)); u32(UInt32(a.sampleRate * 4)); u16(4); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(UInt32(dataBytes))
        var pcm = [Int16](repeating: 0, count: frames * 2)
        var i: Int = 0
        while i < frames {
            pcm[i * 2] = pcm16(i < a.left.count ? a.left[i] : 0)
            pcm[i * 2 + 1] = pcm16(i < a.right.count ? a.right[i] : 0)
            i += 1
        }
        pcm.withUnsafeBytes { d.append(contentsOf: $0) }
        return d
    }

    private static func pcm16(_ v: Float) -> Int16 {
        let c: Float = v.isFinite ? Swift.min(Swift.max(v, -1), 1) : 0
        return Int16((c * 32767).rounded())
    }

    // MARK: Quality

    struct VideoSampleDTO: Codable { var time: Double; var width: Int; var height: Int; var rgba: Blob }
    struct VideoQualityParams: Codable { var plan: String; var samples: [VideoSampleDTO]; var audio: AudioStatsDTO? }
    struct VideoQualityResult: Codable {
        var passed: Bool
        var score: Int
        var summaryKorean: String
        var summaryEnglish: String
        var issues: [String]
        /// VideoQuality.exposureGain: the light to multiply by on another pass (1 = none).
        var exposureGain: Double
        /// A blank or frozen frame: the other renderer on another pass.
        var blankOrFrozen: Bool
    }

    static func videoQuality(_ p: VideoQualityParams) throws -> VideoQualityResult {
        var plan: VideoPlan = try videoPlan(p.plan)
        let frames: [(time: Double, image: PixelImage)] = p.samples.map { s in
            (s.time, PixelImage(width: s.width, height: s.height, rgba: s.rgba.bytes))
        }
        // The samples are small copies of the frames: the check measures them at their own size.
        if let first = frames.first?.image {
            plan.width = first.width
            plan.height = first.height
        }
        let report: VideoQuality.Report = VideoQuality.check(plan, frames: frames, audio: p.audio?.stats)
        return VideoQualityResult(passed: report.passed, score: report.score, summaryKorean: report.summary(korean: true),
                                  summaryEnglish: report.summary(korean: false), issues: report.issues.map { $0.kind.rawValue },
                                  exposureGain: VideoQuality.exposureGain(report),
                                  blankOrFrozen: report.issues.contains { $0.kind == .blank || $0.kind == .frozen })
    }

    // MARK: Photographs from the open archives (VideoMediaFetcher's Core side)

    struct VideoQueryDTO: Codable { var provider: String; var text: String; var kind: String; var count: Int; var url: String? }
    struct VideoPlanParams: Codable { var plan: String }
    struct VideoMediaParseParams: Codable { var provider: String; var data: Blob; var text: String; var kind: String; var count: Int }
    struct VideoMediaItemDTO: Codable { var item: MediaItem; var credit: String }
    struct VideoWordsParams: Codable { var setting: String; var timeOfDay: String; var subjects: [String] }
    struct VideoCreditsParams: Codable { var plan: String; var items: [MediaItem]; var korean: Bool }
    struct VideoCreditsResult: Codable { var plan: String; var added: Int }

    // MARK: The library (VideoResult as the iPad wrote it, so a Videos folder reads the same on both)

    struct VideoNote: Codable {
        var id: UUID
        var fileName: String
        var subtitleName: String?
        var title: String
        var style: VideoBrief.Style
        var seconds: Double
        var width: Int
        var height: Int
        var fps: Int
        var created: Date
        var request: String
        var renderer: String
        var report: String
        var passed: Bool
        var score: Int
        var credits: [String]
        var renderSeconds: Double
        var brief: VideoBrief?
    }

    /// The app's side of a note: dates in Unix seconds, the brief as JSON text.
    struct VideoNoteDTO: Codable {
        var id: String
        var fileName: String
        var subtitleName: String?
        var title: String
        var style: String
        var seconds: Double
        var width: Int
        var height: Int
        var fps: Int
        var created: Double
        var request: String
        var renderer: String
        var report: String
        var passed: Bool
        var score: Int
        var credits: [String]
        var renderSeconds: Double
        var brief: String?
    }
    struct VideoNoteWriteParams: Codable { var path: String; var note: VideoNoteDTO }
    struct VideoNotesReadParams: Codable { var folder: String }

    static func noteDTO(_ n: VideoNote) -> VideoNoteDTO {
        VideoNoteDTO(id: n.id.uuidString, fileName: n.fileName, subtitleName: n.subtitleName, title: n.title, style: n.style.rawValue,
                     seconds: n.seconds, width: n.width, height: n.height, fps: n.fps, created: n.created.timeIntervalSince1970,
                     request: n.request, renderer: n.renderer, report: n.report, passed: n.passed, score: n.score, credits: n.credits,
                     renderSeconds: n.renderSeconds, brief: n.brief.flatMap { try? videoJSON($0) })
    }

    static func note(_ d: VideoNoteDTO) throws -> VideoNote {
        guard let style = VideoBrief.Style(rawValue: d.style) else { throw RPCError.invalid("unknown video style \(d.style)") }
        return VideoNote(id: UUID(uuidString: d.id) ?? UUID(), fileName: d.fileName, subtitleName: d.subtitleName, title: d.title, style: style,
                         seconds: d.seconds, width: d.width, height: d.height, fps: d.fps, created: Date(timeIntervalSince1970: d.created),
                         request: d.request, renderer: d.renderer, report: d.report, passed: d.passed, score: d.score, credits: d.credits,
                         renderSeconds: d.renderSeconds, brief: try d.brief.map { try videoBrief($0) })
    }

    struct VideoEditParams: Codable { var text: String; var hasVideo: Bool; var spaceOpen: Bool }
    struct VideoFileNameParams: Codable { var title: String; var time: Double }

    func registerVideo() {
        rpc.on("video.prepare", .pure) { (p: VideoPrepareParams) in try HostState.prepareVideo(p) }

        // Which sentences change the last video (VideoRouting), and whether a typed request is a change.
        rpc.on("video.isVideoEdit", .pure) { (p: VideoEditParams) in
            BoolResult(value: VideoRouting.isVideoEdit(p.text, parsed: CommandGrammar().parse(p.text), hasVideo: p.hasVideo, spaceOpen: p.spaceOpen))
        }
        rpc.on("video.isEdit", .pure) { (p: TextParams) in BoolResult(value: VideoBrief.isEdit(p.text)) }
        rpc.on("video.fileName", .pure) { (p: VideoFileNameParams) in
            StringResult(value: VideoAssembly.fileName(title: p.title, date: Date(timeIntervalSince1970: p.time)))
        }

        // Frames: a session per video and process, then stretches of frames in order.
        rpc.on("video.session.open", .pure) { [unowned self] (p: VideoSessionParams) -> VideoSessionResult in
            guard let mode = VideoSession.Mode(rawValue: p.mode) else { throw RPCError.invalid("unknown video mode \(p.mode)") }
            let plan: VideoPlan = try HostState.videoPlan(p.plan)
            var pictures: [Int: (width: Double, height: Double)] = [:]
            for picture in p.pictures ?? [] { pictures[picture.shot] = (picture.width, picture.height) }
            let session = VideoSession(plan: plan, mode: mode, pictures: pictures)
            let h: Handle = self.store("video", session)
            let size = session.pictureSize
            return VideoSessionResult(h: h.h, pictureWidth: size.width, pictureHeight: size.height, frameCount: plan.frameCount)
        }
        rpc.on("video.session.frames", .pure) { [unowned self] (p: VideoFramesParams) -> VideoFramesResult in
            let session: VideoSession = try self.get(p.h, VideoSession.self)
            let total: Int = session.plan.frameCount
            let from: Int = Swift.max(p.from, 0)
            let to: Int = Swift.min(from + Swift.max(p.count, 0), total)
            return session.lock.withLock {
                VideoFramesResult(frames: from < to ? (from..<to).map { HostState.videoFrame(session, index: $0) } : [])
            }
        }

        rpc.on("video.soundtrack", .pure) { (p: VideoSoundParams) in try HostState.videoSound(p) }
        rpc.on("video.quality", .pure) { (p: VideoQualityParams) in try HostState.videoQuality(p) }

        // Photographs: what to search for, the archives' answers read, the end credits.
        rpc.on("video.media.queries", .pure) { (p: VideoPlanParams) -> [VideoQueryDTO] in
            let plan: VideoPlan = try HostState.videoPlan(p.plan)
            return MediaSources.queries(for: plan).map { provider, query in
                VideoQueryDTO(provider: provider.rawValue, text: query.text, kind: query.kind.rawValue, count: query.count,
                              url: MediaSources.searchURL(provider, query)?.absoluteString)
            }
        }
        rpc.on("video.media.searchURL", .pure) { (p: VideoQueryDTO) -> StringResult in
            guard let provider = MediaProvider(rawValue: p.provider), let kind = MediaKind(rawValue: p.kind) else { throw RPCError.invalid("bad media query") }
            return StringResult(value: MediaSources.searchURL(provider, MediaQuery(text: p.text, kind: kind, count: p.count))?.absoluteString ?? "")
        }
        rpc.on("video.media.parse", .pure) { (p: VideoMediaParseParams) -> [VideoMediaItemDTO] in
            guard let provider = MediaProvider(rawValue: p.provider), let kind = MediaKind(rawValue: p.kind) else { throw RPCError.invalid("bad media query") }
            return MediaSources.parse(provider, p.data.data, query: MediaQuery(text: p.text, kind: kind, count: p.count))
                .map { VideoMediaItemDTO(item: $0, credit: $0.credit) }
        }
        rpc.on("video.media.searchWords", .pure) { (p: VideoWordsParams) in
            StringResult(value: MediaSources.searchWords(setting: p.setting, timeOfDay: p.timeOfDay, subjects: p.subjects))
        }
        rpc.on("video.credits", .pure) { (p: VideoCreditsParams) -> VideoCreditsResult in
            var plan: VideoPlan = try HostState.videoPlan(p.plan)
            let added: [TextOverlay] = VideoAssembly.creditOverlays(p.items, duration: plan.duration, korean: p.korean)
            plan.overlays += added
            return VideoCreditsResult(plan: try HostState.videoJSON(plan), added: added.count)
        }

        // The library's notes (Videos/<name>.json), written and read the iPad's way.
        rpc.on("video.note.write", .pure) { (p: VideoNoteWriteParams) -> Empty in
            let data: Data = try JSONEncoder().encode(try HostState.note(p.note))
            try data.write(to: URL(fileURLWithPath: p.path), options: .atomic)
            return Empty()
        }
        rpc.on("video.notes.read", .pure) { (p: VideoNotesReadParams) -> [VideoNoteDTO] in
            let folder = URL(fileURLWithPath: p.folder, isDirectory: true)
            let files: [URL] = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            let decoder = JSONDecoder()
            var out: [VideoNoteDTO] = []
            for file in files where file.pathExtension.lowercased() == "json" {
                guard let data = try? Data(contentsOf: file), let n = try? decoder.decode(VideoNote.self, from: data) else { continue }
                out.append(HostState.noteDTO(n))
            }
            return out
        }
    }
}
