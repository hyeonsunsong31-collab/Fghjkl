import Foundation

/// Numbers that describe one rendered frame, for the automatic quality check.
public struct FrameStats: Equatable {
    public var width: Int
    public var height: Int
    /// Average brightness (Rec. 709 luma of the sRGB values), 0…1.
    public var meanLuma: Double
    /// Standard deviation of the luma: how much light and shade the picture has, 0…0.5.
    public var contrast: Double
    /// Share of pixels that are practically black / practically white.
    public var darkFraction: Double
    public var brightFraction: Double
    /// Hasler–Süsstrunk colourfulness on the 0…255 scale: 0 grey, ~33 slightly,
    /// ~59 averagely, 109+ extremely colourful.
    public var colorfulness: Double
    /// Mean luma gradient between neighbouring pixels: detail and sharpness, 0…1.
    public var detail: Double
    /// Colours (4 bits a channel) that cover at least 0.1% of the picture.
    public var distinctColors: Int

    /// One flat colour (a render that drew nothing).
    public var blank: Bool { contrast < 0.012 && distinctColors < 6 }

    public init(width: Int, height: Int, meanLuma: Double, contrast: Double, darkFraction: Double, brightFraction: Double, colorfulness: Double, detail: Double, distinctColors: Int) {
        self.width = width
        self.height = height
        self.meanLuma = meanLuma
        self.contrast = contrast
        self.darkFraction = darkFraction
        self.brightFraction = brightFraction
        self.colorfulness = colorfulness
        self.detail = detail
        self.distinctColors = distinctColors
    }
}

/// Checks a finished video the way a person would glance at it: frames that are empty,
/// too dark or burnt out, shots where nothing moves although something should, sudden
/// flicker, and a soundtrack that is silent, too quiet or distorted. The app samples a
/// few frames while it encodes and fixes what it can before handing the video over.
public enum VideoQuality {
    /// Luma of an 8-bit pixel (typed steps: the one-line sum was slow to type-check).
    @inline(__always)
    public static func luma(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> Double {
        let lr: Double = 0.2126 * Double(r)
        let lg: Double = 0.7152 * Double(g)
        let lb: Double = 0.0722 * Double(b)
        return lr + lg + lb
    }

    public struct Issue: Equatable {
        public enum Kind: String, Codable, CaseIterable {
            case badSize, blank, tooDark, tooBright, lowContrast, frozen, flicker
            case silentAudio, quietAudio, clippedAudio, invalidAudio
        }

        /// What the app can do about it.
        public enum Fix: Equatable {
            /// Multiply the picture's light by this factor.
            case exposure(Double)
            /// Render the frames again (another seed or the other renderer).
            case rerender
            /// Mix the soundtrack again with other levels.
            case remixAudio
        }

        public var kind: Kind
        /// Seconds into the video (nil = the whole video).
        public var time: Double?
        public var fix: Fix?

        /// Problems that make the video unusable as it is.
        public var severe: Bool { [.badSize, .blank, .frozen, .silentAudio, .invalidAudio].contains(kind) }

        public var penalty: Int {
            switch kind {
            case .badSize, .invalidAudio: return 40
            case .blank, .frozen: return 30
            case .silentAudio: return 20
            case .tooDark, .tooBright: return 15
            case .flicker, .clippedAudio: return 10
            case .lowContrast, .quietAudio: return 5
            }
        }

        public func describe(korean: Bool) -> String {
            let what: String
            switch kind {
            case .badSize: what = korean ? "프레임 크기가 맞지 않음" : "frames of the wrong size"
            case .blank: what = korean ? "아무것도 그려지지 않은 빈 화면" : "a blank frame"
            case .tooDark: what = korean ? "너무 어두운 장면" : "a scene that is too dark"
            case .tooBright: what = korean ? "너무 밝아 하얗게 날아간 장면" : "a washed-out, overexposed scene"
            case .lowContrast: what = korean ? "대비가 낮아 흐릿한 장면" : "a flat, low-contrast scene"
            case .frozen: what = korean ? "움직여야 하는데 멈춘 장면" : "a shot where nothing moves"
            case .flicker: what = korean ? "밝기가 갑자기 바뀌는 깜박임" : "a sudden flicker in brightness"
            case .silentAudio: what = korean ? "소리가 거의 없음" : "almost no sound"
            case .quietAudio: what = korean ? "소리가 너무 작음" : "sound that is too quiet"
            case .clippedAudio: what = korean ? "소리가 찢어짐(클리핑)" : "clipped, distorted sound"
            case .invalidAudio: what = korean ? "잘못된 오디오 샘플" : "invalid audio samples"
            }
            guard let t = time else { return what }
            let s: String = String(format: "%.1f", t)
            return korean ? "\(what) (\(s)초)" : "\(what) at \(s) s"
        }

        public init(kind: Kind, time: Double? = nil, fix: Fix? = nil) {
            self.kind = kind
            self.time = time
            self.fix = fix
        }
    }

    public struct Report: Equatable {
        public var times: [Double]
        public var frames: [FrameStats]
        /// Mean luma change between each sampled frame and the one before (0 for the first).
        public var motion: [Double]
        public var audio: AudioStats?
        public var issues: [Issue]

        public var score: Int {
            var total: Int = 100
            var counted: Set<Issue.Kind> = []
            for issue in issues {
                // The first of each kind costs the full penalty, repeats a third of it.
                total -= counted.contains(issue.kind) ? issue.penalty / 3 : issue.penalty
                counted.insert(issue.kind)
            }
            return Swift.max(total, 0)
        }

        public var passed: Bool { !issues.contains { $0.severe } && score >= 60 }

        /// The fixes to try, each once.
        public var fixes: [Issue.Fix] {
            var out: [Issue.Fix] = []
            for issue in issues {
                guard let f = issue.fix, !out.contains(f) else { continue }
                out.append(f)
            }
            return out
        }

        public func summary(korean: Bool) -> String {
            if issues.isEmpty {
                return korean ? "품질 검사 통과 (\(score)/100)." : "Quality check passed (\(score)/100)."
            }
            // Name each kind once, at its first time.
            var seen: Set<Issue.Kind> = []
            var parts: [String] = []
            for issue in issues where !seen.contains(issue.kind) {
                seen.insert(issue.kind)
                parts.append(issue.describe(korean: korean))
            }
            let list: String = parts.joined(separator: korean ? ", " : "; ")
            if passed {
                return korean ? "품질 검사 통과 (\(score)/100). 참고: \(list)." : "Quality check passed (\(score)/100). Note: \(list)."
            }
            return korean ? "품질 검사에서 문제가 발견되었습니다 (\(score)/100): \(list)." : "The quality check found problems (\(score)/100): \(list)."
        }

        public init(times: [Double], frames: [FrameStats], motion: [Double], audio: AudioStats? = nil, issues: [Issue]) {
            self.times = times
            self.frames = frames
            self.motion = motion
            self.audio = audio
            self.issues = issues
        }
    }

    // MARK: Measuring

    /// Statistics of a frame, sampled on a grid of at most `maxSamples` points.
    public static func stats(_ image: PixelImage, maxSamples: Int = 65536) -> FrameStats {
        let w: Int = image.width
        let h: Int = image.height
        let step: Int = gridStep(width: w, height: h, maxSamples: maxSamples)
        var n: Int = 0
        var sum: Double = 0
        var sumSq: Double = 0
        var dark: Int = 0
        var bright: Int = 0
        var rgSum: Double = 0
        var rgSq: Double = 0
        var ybSum: Double = 0
        var ybSq: Double = 0
        var gradient: Double = 0
        var gradientCount: Int = 0
        var bins = [Int](repeating: 0, count: 4096)
        func measurePixels(_ px: UnsafeBufferPointer<UInt8>, _ hist: inout UnsafeMutableBufferPointer<Int>) {
            var y: Int = 0
            while y < h {
                var x: Int = 0
                while x < w {
                    let i: Int = (y * w + x) * 4
                    let r: Double = Double(px[i]) / 255
                    let g: Double = Double(px[i + 1]) / 255
                    let b: Double = Double(px[i + 2]) / 255
                    let l: Double = 0.2126 * r + 0.7152 * g + 0.0722 * b
                    sum += l
                    sumSq += l * l
                    if l < 0.04 { dark += 1 }
                    if l > 0.97 { bright += 1 }
                    let rg: Double = (r - g) * 255
                    let yb: Double = (0.5 * (r + g) - b) * 255
                    rgSum += rg
                    rgSq += rg * rg
                    ybSum += yb
                    ybSq += yb * yb
                    let hr: Int = Int(px[i]) >> 4
                    let hg: Int = Int(px[i + 1]) >> 4
                    let hb: Int = Int(px[i + 2]) >> 4
                    let bin: Int = (hr << 8) | (hg << 4) | hb
                    hist[bin] += 1
                    if x + 1 < w && y + 1 < h {
                        let j: Int = i + 4
                        let k: Int = i + w * 4
                        let rx: Double = 0.2126 * Double(px[j])
                        let gx: Double = 0.7152 * Double(px[j + 1])
                        let bx: Double = 0.0722 * Double(px[j + 2])
                        let lx: Double = (rx + gx + bx) / 255
                        let ry: Double = 0.2126 * Double(px[k])
                        let gy: Double = 0.7152 * Double(px[k + 1])
                        let by: Double = 0.0722 * Double(px[k + 2])
                        let ly: Double = (ry + gy + by) / 255
                        gradient += Swift.abs(lx - l) + Swift.abs(ly - l)
                        gradientCount += 1
                    }
                    n += 1
                    x += step
                }
                y += step
            }
        }
        image.rgba.withUnsafeBufferPointer { (px: UnsafeBufferPointer<UInt8>) -> Void in bins.withUnsafeMutableBufferPointer { (hist: inout UnsafeMutableBufferPointer<Int>) -> Void in measurePixels(px, &hist) } }
        let count: Double = Double(Swift.max(n, 1))
        let mean: Double = sum / count
        let variance: Double = Swift.max(sumSq / count - mean * mean, 0)
        let rgMean: Double = rgSum / count
        let ybMean: Double = ybSum / count
        let rgVar: Double = Swift.max(rgSq / count - rgMean * rgMean, 0)
        let ybVar: Double = Swift.max(ybSq / count - ybMean * ybMean, 0)
        let colorfulness: Double = (rgVar + ybVar).squareRoot() + 0.3 * (rgMean * rgMean + ybMean * ybMean).squareRoot()
        let threshold: Int = Swift.max(1, n / 1000)
        var distinct: Int = 0
        for c in bins where c >= threshold { distinct += 1 }
        return FrameStats(width: w, height: h, meanLuma: mean, contrast: variance.squareRoot(), darkFraction: Double(dark) / count,
                          brightFraction: Double(bright) / count, colorfulness: colorfulness,
                          detail: gradient / Double(Swift.max(gradientCount, 1)), distinctColors: distinct)
    }

    /// Mean luma difference between two frames of the same size, 0…1 (1 for a size mismatch).
    public static func difference(_ a: PixelImage, _ b: PixelImage, maxSamples: Int = 65536) -> Double {
        guard a.width == b.width && a.height == b.height else { return 1 }
        let w: Int = a.width
        let h: Int = a.height
        let step: Int = gridStep(width: w, height: h, maxSamples: maxSamples)
        var total: Double = 0
        var n: Int = 0
        a.rgba.withUnsafeBufferPointer { (pa: UnsafeBufferPointer<UInt8>) in
            b.rgba.withUnsafeBufferPointer { (pb: UnsafeBufferPointer<UInt8>) in
                var y: Int = 0
                while y < h {
                    var x: Int = 0
                    while x < w {
                        let i: Int = (y * w + x) * 4
                        let la: Double = VideoQuality.luma(pa[i], pa[i + 1], pa[i + 2])
                        let lb: Double = VideoQuality.luma(pb[i], pb[i + 1], pb[i + 2])
                        total += Swift.abs(la - lb)
                        n += 1
                        x += step
                    }
                    y += step
                }
            }
        }
        return total / 255 / Double(Swift.max(n, 1))
    }

    public static func gridStep(width: Int, height: Int, maxSamples: Int) -> Int {
        let area: Double = Double(Swift.max(width * height, 1))
        return Swift.max(1, Int((area / Double(Swift.max(maxSamples, 1))).squareRoot().rounded(.up)))
    }

    // MARK: Checking

    /// When to look: two moments inside every shot (away from its transitions), so a
    /// frozen shot shows as two equal frames, and at most `maxCount` in all.
    public static func sampleTimes(_ plan: VideoPlan, maxCount: Int = 24) -> [Double] {
        var out: [Double] = []
        for shot in plan.shots {
            for f in [0.35, 0.75] {
                let t: Double = shot.start + shot.duration * f
                if t < plan.duration { out.append(t) }
            }
        }
        if out.count > maxCount {
            let stride: Double = Double(out.count) / Double(maxCount)
            var picked: [Double] = []
            var i: Double = 0
            while Int(i) < out.count && picked.count < maxCount {
                picked.append(out[Int(i)])
                i += stride
            }
            out = picked
        }
        return out
    }

    /// Whether something in a shot should visibly move: a travelling actor, an animated
    /// action, a camera move, or weather and effects.
    public static func shotMoves(_ shot: VideoShot) -> Bool {
        let still: Set<String> = ["idle", "stand", "sit", "sleep", "float", "rest", "pose"]
        for actor in shot.actors {
            if let first = actor.keys.first, let last = actor.keys.last, first.position.distance(last.position) > 0.3 { return true }
            if !still.contains(actor.action) { return true }
        }
        let c: CameraPlan = shot.camera
        if Swift.abs(c.distanceFrom - c.distanceTo) > 0.05 || Swift.abs(c.yawFrom - c.yawTo) > 1 || Swift.abs(c.pitchFrom - c.pitchTo) > 1 { return true }
        if c.targetFrom.distance(c.targetTo) > 0.1 || c.shake > 0.01 { return true }
        if !shot.effects.isEmpty { return true }
        return !["clear", "none", ""].contains(shot.weather)
    }

    /// Checks sampled frames (with their times) and the soundtrack's numbers against the plan.
    public static func check(_ plan: VideoPlan, frames: [(time: Double, image: PixelImage)], audio: AudioStats?) -> Report {
        var issues: [Issue] = []
        var measured: [FrameStats] = []
        var motion: [Double] = []
        var times: [Double] = []
        var previous: (time: Double, image: PixelImage, shot: Int)? = nil
        var shotDifferences: [Int: [Double]] = [:]
        var wrongSize: Bool = false

        for (t, image) in frames {
            let s: FrameStats = VideoQuality.stats(image)
            measured.append(s)
            times.append(t)
            if (image.width != plan.width || image.height != plan.height) && !wrongSize {
                wrongSize = true
                issues.append(Issue(kind: .badSize, time: t, fix: .rerender))
            }
            let (shot, index, _) = plan.shot(at: t)
            let fade = plan.fade(at: t)
            let inFade: Bool = fade.amount > 0.25
            let night: Bool = shot.timeOfDay == "night" || ["space", "dungeon"].contains(shot.setting)

            if !inFade {
                // Measured on every place, time and style: a good night frame averages 0.09–0.3,
                // a good day frame 0.2–0.8, and none is mostly black or mostly white.
                let darkLimit: Double = night ? 0.045 : 0.09
                let blackLimit: Double = night ? 0.025 : 0.05
                if s.blank {
                    issues.append(Issue(kind: .blank, time: t, fix: .rerender))
                } else if s.meanLuma < blackLimit || (s.meanLuma < darkLimit && s.darkFraction > 0.5) {
                    // The fix is a gain on linear light: display brightness goes as gain^(1/2.2).
                    let target: Double = night ? 0.15 : 0.3
                    let gain: Double = Swift.min(Foundation.pow(target / Swift.max(s.meanLuma, 0.005), 2.2), 8)
                    issues.append(Issue(kind: .tooDark, time: t, fix: .exposure(gain)))
                } else if !(fade.white && fade.amount > 0) && (s.brightFraction > 0.55 || s.meanLuma > 0.92) {
                    let gain: Double = Swift.max(Foundation.pow(0.6 / Swift.max(s.meanLuma, 0.01), 2.2), 0.3)
                    issues.append(Issue(kind: .tooBright, time: t, fix: .exposure(gain)))
                } else if s.contrast < 0.03 && !["snow", "sky"].contains(shot.setting) && shot.weather != "fog" {
                    issues.append(Issue(kind: .lowContrast, time: t, fix: nil))
                }
            }

            var change: Double = 0
            if let p = previous, p.image.width == image.width, p.image.height == image.height {
                change = difference(p.image, image)
                let pFade = plan.fade(at: p.time)
                if p.shot == index && pFade.amount < 0.1 && fade.amount < 0.1 {
                    shotDifferences[index, default: []].append(change)
                    // Lightning and explosions flash on purpose.
                    let flashes: Bool = shot.weather == "storm" || shot.effects.contains { ["lightning", "explosion", "flash", "bolt"].contains($0.kind) }
                    if !flashes, let last = measured.dropLast().last, Swift.abs(last.meanLuma - s.meanLuma) > 0.3 {
                        issues.append(Issue(kind: .flicker, time: t, fix: .rerender))
                    }
                }
            }
            motion.append(change)
            previous = (t, image, index)
        }

        // A shot whose sampled frames are (almost) equal although it should move.
        for (index, diffs) in shotDifferences.sorted(by: { $0.key < $1.key }) {
            guard index < plan.shots.count, shotMoves(plan.shots[index]) else { continue }
            if let biggest = diffs.max(), biggest < 0.0015 {
                issues.append(Issue(kind: .frozen, time: plan.shots[index].start + plan.shots[index].duration * 0.5, fix: .rerender))
            }
        }

        if let a = audio {
            let expectsSound: Bool = plan.music != nil || !plan.sounds.isEmpty || !plan.narration.isEmpty
            if !a.finite {
                issues.append(Issue(kind: .invalidAudio, time: nil, fix: .remixAudio))
            } else if expectsSound && (a.silentFraction > 0.9 || a.peak < 0.01) {
                issues.append(Issue(kind: .silentAudio, time: nil, fix: .remixAudio))
            } else {
                if a.clipped > Swift.max(8, Int(a.duration * 2)) || a.peak > 0.999 {
                    issues.append(Issue(kind: .clippedAudio, time: nil, fix: .remixAudio))
                }
                if expectsSound && a.rms < 0.02 {
                    issues.append(Issue(kind: .quietAudio, time: nil, fix: .remixAudio))
                }
            }
        }
        issues.sort { ($0.time ?? 1e9) < ($1.time ?? 1e9) }
        return Report(times: times, frames: measured, motion: motion, audio: audio, issues: issues)
    }

    // MARK: Fixing

    /// Brightens or darkens a frame: the light is scaled in linear space with a soft
    /// shoulder, so highlights roll off instead of clipping.
    public static func exposed(_ image: PixelImage, gain: Double) -> PixelImage {
        guard Swift.abs(gain - 1) > 0.01 else { return image }
        var table = [UInt8](repeating: 0, count: 256)
        let g: Double = Swift.max(gain, 0.001)
        for v in 0..<256 {
            let linear: Double = Foundation.pow(Double(v) / 255, 2.2) * g
            // Reinhard-style shoulder above 0.8 so a big gain does not burn out.
            let knee: Double = 0.8
            let shaped: Double = linear <= knee ? linear : knee + (1 - knee) * (1 - Foundation.exp(-(linear - knee) / (1 - knee)))
            let out: Double = Foundation.pow(Swift.min(Swift.max(shaped, 0), 1), 1 / 2.2) * 255
            table[v] = UInt8(Swift.min(Swift.max(out.rounded(), 0), 255))
        }
        var result: PixelImage = image
        // A function, not nested closures (Swift Playground's type-checker memory limit).
        func applyTable(_ lut: UnsafeBufferPointer<UInt8>, _ px: UnsafeMutableBufferPointer<UInt8>) {
            var i: Int = 0
            let n: Int = px.count
            while i < n {
                px[i] = lut[Int(px[i])]
                px[i + 1] = lut[Int(px[i + 1])]
                px[i + 2] = lut[Int(px[i + 2])]
                i += 4
            }
        }
        table.withUnsafeBufferPointer { (lut: UnsafeBufferPointer<UInt8>) -> Void in
            result.rgba.withUnsafeMutableBufferPointer { (px: inout UnsafeMutableBufferPointer<UInt8>) -> Void in
                applyTable(lut, px)
            }
        }
        return result
    }

    /// The overall exposure correction the report asks for (1 = none): the median of the
    /// frames' requests, so one odd frame does not swing the whole video.
    public static func exposureGain(_ report: Report) -> Double {
        var gains: [Double] = []
        for issue in report.issues {
            if case .exposure(let g)? = issue.fix { gains.append(g) }
        }
        guard !gains.isEmpty else { return 1 }
        // Only correct when a good share of the frames agree.
        if Double(gains.count) < Double(Swift.max(report.frames.count, 1)) * 0.3 { return 1 }
        let sorted: [Double] = gains.sorted()
        return sorted[sorted.count / 2]
    }
}
