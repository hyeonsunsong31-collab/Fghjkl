import Foundation

/// Decisions about putting a finished video together that need no Apple framework: where
/// text sits and how big it is, how a still photograph drifts, the end credits, how long the
/// device will take, and what the file is called. The app's compositor and encoder follow
/// these, and the tests check them on any machine.
public enum VideoAssembly {
    /// A box of text on the picture, in pixels from the top-left corner.
    public struct TextBox: Equatable {
        public var x: Double
        public var y: Double
        public var width: Double
        public var height: Double
        public var fontSize: Double
        public var bold: Bool
        /// 0 left, 0.5 centred, 1 right.
        public var alignment: Double
        /// A dark translucent band behind the text (captions, credits).
        public var backdrop: Bool
        /// A dark outline around each letter (subtitles over any picture).
        public var outline: Bool
        /// A soft drop shadow (titles).
        public var shadow: Bool
        public var maxLines: Int

        public init(x: Double, y: Double, width: Double, height: Double, fontSize: Double, bold: Bool, alignment: Double, backdrop: Bool, outline: Bool, shadow: Bool, maxLines: Int) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
            self.fontSize = fontSize
            self.bold = bold
            self.alignment = alignment
            self.backdrop = backdrop
            self.outline = outline
            self.shadow = shadow
            self.maxLines = maxLines
        }
    }

    /// Where an overlay of each kind goes on a frame of this size.
    public static func layout(_ kind: TextOverlay.Kind, width: Int, height: Int) -> TextBox {
        let w: Double = Double(width)
        let h: Double = Double(height)
        let short: Double = Swift.min(w, h)
        let portrait: Bool = h > w * 1.1
        switch kind {
        case .title:
            return TextBox(x: w * 0.07, y: h * (portrait ? 0.34 : 0.32), width: w * 0.86, height: h * (portrait ? 0.24 : 0.34),
                           fontSize: short * 0.085, bold: true, alignment: 0.5, backdrop: false, outline: false, shadow: true, maxLines: 3)
        case .caption:
            return TextBox(x: w * 0.06, y: h * (portrait ? 0.7 : 0.68), width: w * (portrait ? 0.88 : 0.62), height: h * 0.14,
                           fontSize: short * 0.05, bold: true, alignment: 0, backdrop: true, outline: false, shadow: false, maxLines: 2)
        case .subtitle:
            return TextBox(x: w * 0.08, y: h * (portrait ? 0.78 : 0.8), width: w * 0.84, height: h * (portrait ? 0.12 : 0.15),
                           fontSize: short * 0.046, bold: true, alignment: 0.5, backdrop: false, outline: true, shadow: false, maxLines: 2)
        case .credit:
            return TextBox(x: w * 0.1, y: h * 0.14, width: w * 0.8, height: h * 0.72,
                           fontSize: short * 0.034, bold: false, alignment: 0.5, backdrop: true, outline: false, shadow: false, maxLines: 14)
        }
    }

    /// A rough line break for a box: how many characters fit on a line at a font size, so
    /// long subtitles are split before they are drawn (wide Hangul counts double).
    public static func wrap(_ text: String, box: TextBox) -> [String] {
        let perLine: Double = Swift.max(box.width / (box.fontSize * 0.56), 6)
        var lines: [String] = []
        for paragraph in text.components(separatedBy: "\n") {
            var line: String = ""
            var used: Double = 0
            for word in paragraph.split(separator: " ", omittingEmptySubsequences: true) {
                let w: Double = width(of: String(word))
                let space: Double = line.isEmpty ? 0 : 1
                if used + space + w > perLine && !line.isEmpty {
                    lines.append(line)
                    line = String(word)
                    used = w
                } else {
                    line += (line.isEmpty ? "" : " ") + word
                    used += space + w
                }
            }
            lines.append(line)
        }
        if lines.count > box.maxLines {
            lines = Array(lines.prefix(box.maxLines))
            if var last = lines.popLast() {
                if !last.hasSuffix("…") { last += "…" }
                lines.append(last)
            }
        }
        return lines
    }

    /// Width of a word in average Latin characters (Hangul and other wide letters count two).
    public static func width(of word: String) -> Double {
        var total: Double = 0
        for scalar in word.unicodeScalars {
            let v: UInt32 = scalar.value
            let wide: Bool = (v >= 0x1100 && v <= 0x11FF) || (v >= 0x3000 && v <= 0x9FFF) || (v >= 0xAC00 && v <= 0xD7AF) || (v >= 0xF900 && v <= 0xFAFF)
            total += wide ? 1.8 : 1
        }
        return total
    }

    // MARK: Photographs

    /// The part of a still picture shown at `progress` (0…1) through its shot: a slow push in
    /// or pull out with a drift, filling the frame, never leaving the picture, and the same
    /// every time for the same seed.
    public static func kenBurns(imageWidth: Double, imageHeight: Double, frameWidth: Double, frameHeight: Double, progress: Double,
                         seed: UInt64) -> (x: Double, y: Double, width: Double, height: Double) {
        let iw: Double = Swift.max(imageWidth, 1)
        let ih: Double = Swift.max(imageHeight, 1)
        let aspect: Double = Swift.max(frameWidth, 1) / Swift.max(frameHeight, 1)
        // The largest crop of the picture with the frame's shape.
        var cw: Double = iw
        var ch: Double = iw / aspect
        if ch > ih {
            ch = ih
            cw = ih * aspect
        }
        let zoomIn: Bool = VideoRandom.hash(Int(seed % 9973), 1, seed) < 0.6
        let amount: Double = 1.12 + 0.08 * VideoRandom.hash(Int(seed % 9973), 2, seed)
        let t: Double = progress.clamped(0, 1)
        let eased: Double = t * t * (3 - 2 * t)
        let zoom: Double = zoomIn ? 1 + (amount - 1) * eased : amount - (amount - 1) * eased
        let w: Double = cw / zoom
        let h: Double = ch / zoom
        // Drift from one point to another, chosen from eight directions.
        let angle: Double = Double(Int(VideoRandom.hash(Int(seed % 9973), 3, seed) * 8)) * Double.pi / 4
        let reachX: Double = (iw - w) / 2
        let reachY: Double = (ih - h) / 2
        let drift: Double = (eased - 0.5) * 0.8
        let cx: Double = iw / 2 + cos(angle) * reachX * drift
        let cy: Double = ih / 2 + sin(angle) * reachY * drift
        let x: Double = (cx - w / 2).clamped(0, iw - w)
        let y: Double = (cy - h / 2).clamped(0, ih - h)
        return (x, y, w, h)
    }

    // MARK: Credits

    /// End credits naming every photograph and clip used, shown over the last seconds.
    public static func creditOverlays(_ items: [MediaItem], duration: Double, korean: Bool) -> [TextOverlay] {
        var seen: Set<String> = []
        var lines: [String] = []
        for item in items {
            let key: String = item.provider.rawValue + ":" + item.id
            if seen.contains(key) { continue }
            seen.insert(key)
            lines.append(item.credit)
        }
        guard !lines.isEmpty else { return [] }
        let shown: Int = 8
        var body: [String] = Array(lines.prefix(shown))
        if lines.count > shown {
            let more: Int = lines.count - shown
            body.append(korean ? "외 \(more)건" : "and \(more) more")
        }
        let header: String = korean ? "사진·영상 출처" : "Photographs and footage"
        let length: Double = Swift.min(3.5, Swift.max(duration * 0.3, 1.5))
        let start: Double = Swift.max(duration - length, 0)
        return [TextOverlay(kind: .credit, start: start, end: duration, text: ([header] + body).joined(separator: "\n"))]
    }

    // MARK: Time and files

    /// Seconds a device needs to render, mix and encode the video, from typical costs per
    /// frame (refined by the app's own measurements later).
    public static func estimatedSeconds(_ plan: VideoPlan, gpu3D: Bool, photos: Bool = false) -> Double {
        let frames: Double = Double(plan.frameCount)
        let megapixels: Double = Double(plan.width * plan.height) / 1_000_000
        let perFrame: Double
        if photos {
            perFrame = 0.02 + 0.02 * megapixels
        } else {
            switch plan.style {
            case .flat2D: perFrame = 0.025 + 0.03 * megapixels
            case .pixel2D: perFrame = 0.02 + 0.01 * megapixels
            case .hd2D, .toon3D, .realistic: perFrame = gpu3D ? 0.04 + 0.05 * megapixels : 0.9 + 2.4 * megapixels
            }
        }
        let encode: Double = 0.006 * frames * Swift.max(megapixels, 0.3)
        let sound: Double = 1.5 + 0.12 * plan.duration
        return frames * perFrame + encode + sound
    }

    /// "2026-12-05 Fox in the Forest" (no characters that file systems refuse).
    public static func fileName(title: String, date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm"
        let refused: Set<Character> = ["/", "\\", ":", "?", "*", "\"", "<", ">", "|", "\n", "\r", "\t"]
        var clean: String = String(title.filter { !refused.contains($0) })
        clean = clean.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.count > 60 { clean = String(clean.prefix(60)).trimmingCharacters(in: .whitespaces) }
        if clean.isEmpty { clean = "Kyora video" }
        return f.string(from: date) + " " + clean
    }

    /// The picture size a slow (CPU) 3D renderer works at before enlarging: about 640×360,
    /// never more than the video itself.
    public static func softRenderSize(width: Int, height: Int) -> (width: Int, height: Int) {
        let short: Int = Swift.min(width, height)
        guard short > 360 else { return (width, height) }
        let f: Double = 360 / Double(short)
        let w: Int = Int((Double(width) * f).rounded())
        let h: Int = Int((Double(height) * f).rounded())
        return (w - w % 2, h - h % 2)
    }
}

/// Which spoken or typed sentences change the last video.
public enum VideoRouting {
    /// With a video just made (or the video studio open), is this a change to it ("make it
    /// longer", "now at night", "3D로 바꿔줘")? Sentences the grammar already understands as
    /// another command (music, apps, timers, a design in the open workspace) are not.
    public static func isVideoEdit(_ text: String, parsed: GrammarResult, hasVideo: Bool, spaceOpen: Bool) -> Bool {
        guard hasVideo else { return false }
        let videoIntents: Set<CommandIntent> = [.makeVideo, .refineVideo, .openVideoStudio]
        if let first = parsed.commands.first {
            if videoIntents.contains(first.intent) { return false }
            let designIntents: Set<CommandIntent> = [.generateModel, .refineModel, .createObject, .colorObject, .scaleObject, .setRenderStyle]
            // A confident command of another kind stays what it is.
            if parsed.confidence >= 0.88 && !designIntents.contains(first.intent) { return false }
            // With the workspace open, design words are about the design.
            if spaceOpen && designIntents.contains(first.intent) { return false }
        }
        guard VideoBrief.isEdit(text) else { return false }
        let edit: VideoBrief = VideoBrief.parse(text)
        let about: Set<String> = ["style", "seconds", "setting", "timeOfDay", "weather", "mood", "camera", "actors", "actions", "music",
                                  "genre", "narration", "captions", "speed", "title", "caption", "aspect", "height", "fps", "source", "story"]
        if !edit.stated.intersection(about).isEmpty { return true }
        // Bare changes: "longer", "slower", "again", "다시", "더 길게".
        let lex = Lexed(text)
        return lex.has(VideoVocabulary.longerWords) || lex.has(VideoVocabulary.shorterWords)
            || lex.has(["again", "redo", "one more time", "다시", "한 번 더"])
    }
}
