import Foundation

/// A complete, renderable description of a video: the shots with their characters'
/// paths, camera moves, effects and transitions; the spoken lines and on-screen text; the
/// music and sound cues. Every renderer (2D, pixel art, HD-2D, 3D, realistic) draws the same
/// plan, so a change of style keeps the story, timing and soundtrack.
public struct VideoPlan: Codable, Equatable {
    public var brief: VideoBrief
    public var style: VideoBrief.Style
    public var width: Int
    public var height: Int
    public var fps: Int
    public var duration: Double
    public var title: String
    public var shots: [VideoShot]
    public var narration: [TimedText]
    /// Text drawn on the picture: the title card, the user's words, subtitles.
    public var overlays: [TextOverlay]
    public var music: MusicSpec?
    public var sounds: [SoundCue]
    public var seed: UInt64

    public var frameCount: Int { Swift.max(1, Int((duration * Double(fps)).rounded())) }

    /// The shot playing at time `t` and the time inside it.
    public func shot(at t: Double) -> (shot: VideoShot, index: Int, local: Double) {
        var index = 0
        for (i, s) in shots.enumerated() where t >= s.start - 1e-9 { index = i }
        let s: VideoShot = shots[index]
        return (s, index, Swift.min(Swift.max(t - s.start, 0), s.duration))
    }

    /// Black or white over the picture at time `t` for the transitions (0 = none).
    public func fade(at t: Double) -> (amount: Double, white: Bool) {
        let (s, index, local) = shot(at: t)
        var amount: Double = 0
        var white = false
        let inLength: Double = Swift.min(0.45, s.duration / 3)
        switch s.transitionIn {
        case .fade, .iris:
            if local < inLength { amount = 1 - local / inLength }
        case .flash:
            if local < 0.25 {
                amount = 1 - local / 0.25
                white = true
            }
        case .cut: break
        }
        // Fade out before the next shot fades in, and at the very end.
        let next: VideoShot? = index + 1 < shots.count ? shots[index + 1] : nil
        let remaining: Double = s.duration - local
        if let n = next, n.transitionIn == .fade || n.transitionIn == .iris {
            let outLength: Double = Swift.min(0.45, s.duration / 3)
            if remaining < outLength { amount = Swift.max(amount, 1 - remaining / outLength) }
        }
        if next == nil {
            let outLength: Double = Swift.min(0.6, s.duration / 3)
            if remaining < outLength { amount = Swift.max(amount, 1 - remaining / outLength) }
        }
        return (amount.clamped(0, 1), white)
    }

    /// The storyboard in words, for the chat and the studio panel.
    public func storyboard(korean: Bool) -> [String] {
        shots.enumerated().map { i, s in
            let from: String = String(format: "%.1f", s.start)
            let to: String = String(format: "%.1f", s.start + s.duration)
            return korean ? "장면 \(i + 1) (\(from)–\(to)초): \(s.summaryKorean)" : "Shot \(i + 1) (\(from)–\(to) s): \(s.summary)"
        }
    }

    /// Subtitles in SubRip format.
    public func srt() -> String {
        var lines: [TimedText] = narration
        if lines.isEmpty { lines = overlays.filter { $0.kind == .subtitle }.map { TimedText(start: $0.start, end: $0.end, text: $0.text) } }
        var out = ""
        for (i, l) in lines.enumerated() {
            out += "\(i + 1)\n\(Self.srtTime(l.start)) --> \(Self.srtTime(l.end))\n\(l.text)\n\n"
        }
        return out
    }

    public static func srtTime(_ t: Double) -> String {
        let ms: Int = Int((t * 1000).rounded())
        let h: Int = ms / 3_600_000
        let m: Int = (ms / 60_000) % 60
        let s: Int = (ms / 1000) % 60
        let f: Int = ms % 1000
        return String(format: "%02d:%02d:%02d,%03d", h, m, s, f)
    }

    public init(brief: VideoBrief, style: VideoBrief.Style, width: Int, height: Int, fps: Int, duration: Double, title: String, shots: [VideoShot], narration: [TimedText], overlays: [TextOverlay], music: MusicSpec? = nil, sounds: [SoundCue], seed: UInt64) {
        self.brief = brief
        self.style = style
        self.width = width
        self.height = height
        self.fps = fps
        self.duration = duration
        self.title = title
        self.shots = shots
        self.narration = narration
        self.overlays = overlays
        self.music = music
        self.sounds = sounds
        self.seed = seed
    }
}

/// One continuous shot.
public struct VideoShot: Codable, Equatable {
    public enum Transition: String, Codable { case cut, fade, flash, iris }

    public var start: Double
    public var duration: Double
    /// Story beat ("intro", "action", "climax", "ending", "scenery") — used for wording.
    public var beat: String
    public var setting: String
    public var timeOfDay: String
    public var weather: String
    public var camera: CameraPlan
    public var actors: [ActorTrack]
    public var effects: [ShotEffect]
    public var transitionIn: Transition
    public var summary: String
    public var summaryKorean: String
    /// Varies the scenery between shots of the same place.
    public var sceneSeed: UInt64

    /// The actor the camera keeps in view.
    public var focus: ActorTrack? { actors.first { $0.id == camera.focus } ?? actors.first }

    public init(start: Double, duration: Double, beat: String, setting: String, timeOfDay: String, weather: String, camera: CameraPlan, actors: [ActorTrack], effects: [ShotEffect], transitionIn: Transition, summary: String, summaryKorean: String, sceneSeed: UInt64) {
        self.start = start
        self.duration = duration
        self.beat = beat
        self.setting = setting
        self.timeOfDay = timeOfDay
        self.weather = weather
        self.camera = camera
        self.actors = actors
        self.effects = effects
        self.transitionIn = transitionIn
        self.summary = summary
        self.summaryKorean = summaryKorean
        self.sceneSeed = sceneSeed
    }
}

/// How the camera moves through a shot. Values are in world units (metres) and degrees.
public struct CameraPlan: Codable, Equatable {
    public var move: String
    /// Actor the camera frames (nil = the scene).
    public var focus: Int?
    /// Distance from the target at the start and end of the shot.
    public var distanceFrom: Double
    public var distanceTo: Double
    /// Horizontal angle around the target (0 = in front, looking towards -z), start and end.
    public var yawFrom: Double
    public var yawTo: Double
    /// Vertical angle (positive looks down on the scene), start and end.
    public var pitchFrom: Double
    public var pitchTo: Double
    /// Where the camera looks, start and end: a point in the scene, or an offset from the
    /// focus actor when there is one (room ahead of a runner, a little above a flyer).
    public var targetFrom: P3
    public var targetTo: P3
    /// Vertical field of view in degrees.
    public var fov: Double
    public var ease: Ease
    /// Hand-held wobble (0…1).
    public var shake: Double

    public init(move: String, focus: Int? = nil, distanceFrom: Double, distanceTo: Double, yawFrom: Double, yawTo: Double, pitchFrom: Double, pitchTo: Double, targetFrom: P3, targetTo: P3, fov: Double, ease: Ease, shake: Double) {
        self.move = move
        self.focus = focus
        self.distanceFrom = distanceFrom
        self.distanceTo = distanceTo
        self.yawFrom = yawFrom
        self.yawTo = yawTo
        self.pitchFrom = pitchFrom
        self.pitchTo = pitchTo
        self.targetFrom = targetFrom
        self.targetTo = targetTo
        self.fov = fov
        self.ease = ease
        self.shake = shake
    }
}

/// A character or thing moving through a shot.
public struct ActorTrack: Codable, Equatable {
    public var id: Int
    public var kind: String
    /// Main colour as "#RRGGBB".
    public var color: String
    /// Secondary colour (belly, clothes, trim).
    public var accent: String
    public var scale: Double
    public var action: String
    public var keys: [MotionKey]
    /// Shifts the gait so a group does not move in lockstep.
    public var phaseOffset: Double
    /// Seconds from the shot start when it appears and leaves (outside: hidden).
    public var appear: Double
    public var leave: Double
    /// A last action from `finaleAt` on (a jump of joy after the catch, falling asleep).
    public var finale: String?
    public var finaleAt: Double = 1e9
    /// Cumulative path length at each key (for gait phase), filled by `prepared()`.
    public var arc: [Double] = []

    /// The action at shot time `t`.
    public func action(at t: Double) -> String {
        if let f = finale, t >= finaleAt { return f }
        return action
    }

    /// Precompute path lengths.
    public func prepared() -> ActorTrack {
        var t = self
        var total: Double = 0
        var out: [Double] = []
        for (i, k) in keys.enumerated() {
            if i > 0 {
                let step: Double = k.position.distance(keys[i - 1].position)
                total += step
            }
            out.append(total)
        }
        t.arc = out
        return t
    }

    public init(id: Int, kind: String, color: String, accent: String, scale: Double, action: String, keys: [MotionKey], phaseOffset: Double, appear: Double, leave: Double, finale: String? = nil, finaleAt: Double = 1e9, arc: [Double] = []) {
        self.id = id
        self.kind = kind
        self.color = color
        self.accent = accent
        self.scale = scale
        self.action = action
        self.keys = keys
        self.phaseOffset = phaseOffset
        self.appear = appear
        self.leave = leave
        self.finale = finale
        self.finaleAt = finaleAt
        self.arc = arc
    }
}

public struct MotionKey: Codable, Equatable {
    public var t: Double
    public var position: P3
    /// Easing of the segment that ends at this key.
    public var ease: Ease = .linear

    public init(_ t: Double, _ position: P3, _ ease: Ease = .linear) {
        self.t = t
        self.position = position
        self.ease = ease
    }
}

/// Fireworks, sparkles, smoke, splashes and the weather.
public struct ShotEffect: Codable, Equatable {
    public var kind: String
    public var start: Double
    public var duration: Double
    public var position: P3
    public var intensity: Double
    public var color: String?

    public init(kind: String, start: Double, duration: Double, position: P3, intensity: Double, color: String? = nil) {
        self.kind = kind
        self.start = start
        self.duration = duration
        self.position = position
        self.intensity = intensity
        self.color = color
    }
}

public struct TimedText: Codable, Equatable {
    public var start: Double
    public var end: Double
    public var text: String

    public init(start: Double, end: Double, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }
}

public struct TextOverlay: Codable, Equatable {
    public enum Kind: String, Codable { case title, caption, subtitle, credit }
    public var kind: Kind
    public var start: Double
    public var end: Double
    public var text: String

    /// Fade in and out over 0.4 s (0…1).
    public func opacity(at t: Double) -> Double {
        guard t >= start && t <= end else { return 0 }
        let fadeLength: Double = Swift.min(0.4, (end - start) / 3)
        let a: Double = Swift.min((t - start) / fadeLength, (end - t) / fadeLength)
        return a.clamped(0, 1)
    }

    public init(kind: Kind, start: Double, end: Double, text: String) {
        self.kind = kind
        self.start = start
        self.end = end
        self.text = text
    }
}

/// What the music should be: generated by `VideoSoundtrack`.
public struct MusicSpec: Codable, Equatable {
    public var mood: String
    /// "chiptune", "orchestral", "piano", "pop", "cinematic", "playful", "electronic", "lofi", "rock", "jazz", "acoustic".
    public var genre: String
    public var tempo: Double
    /// MIDI note of the key's root (60 = middle C).
    public var root: Int
    public var minor: Bool
    /// Chord roots as scale degrees (0-based), one per bar.
    public var progression: [Int]
    public var seed: UInt64

    public init(mood: String, genre: String, tempo: Double, root: Int, minor: Bool, progression: [Int], seed: UInt64) {
        self.mood = mood
        self.genre = genre
        self.tempo = tempo
        self.root = root
        self.minor = minor
        self.progression = progression
        self.seed = seed
    }
}

/// A sound effect or ambience at a time.
public struct SoundCue: Codable, Equatable {
    public var time: Double
    public var kind: String
    public var duration: Double
    public var gain: Double
    /// -1 (left) … 1 (right).
    public var pan: Double

    public init(time: Double, kind: String, duration: Double, gain: Double, pan: Double) {
        self.time = time
        self.kind = kind
        self.duration = duration
        self.gain = gain
        self.pan = pan
    }
}
