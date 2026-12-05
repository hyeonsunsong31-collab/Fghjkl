import Foundation

/// A complete, renderable description of a video: the shots with their characters'
/// paths, camera moves, effects and transitions; the spoken lines and on-screen text; the
/// music and sound cues. Every renderer (2D, pixel art, HD-2D, 3D, realistic) draws the same
/// plan, so a change of style keeps the story, timing and soundtrack.
struct VideoPlan: Codable, Equatable {
    var brief: VideoBrief
    var style: VideoBrief.Style
    var width: Int
    var height: Int
    var fps: Int
    var duration: Double
    var title: String
    var shots: [VideoShot]
    var narration: [TimedText]
    /// Text drawn on the picture: the title card, the user's words, subtitles.
    var overlays: [TextOverlay]
    var music: MusicSpec?
    var sounds: [SoundCue]
    var seed: UInt64

    var frameCount: Int { Swift.max(1, Int((duration * Double(fps)).rounded())) }

    /// The shot playing at time `t` and the time inside it.
    func shot(at t: Double) -> (shot: VideoShot, index: Int, local: Double) {
        var index = 0
        for (i, s) in shots.enumerated() where t >= s.start - 1e-9 { index = i }
        let s: VideoShot = shots[index]
        return (s, index, Swift.min(Swift.max(t - s.start, 0), s.duration))
    }

    /// Black or white over the picture at time `t` for the transitions (0 = none).
    func fade(at t: Double) -> (amount: Double, white: Bool) {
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
    func storyboard(korean: Bool) -> [String] {
        shots.enumerated().map { i, s in
            let from: String = String(format: "%.1f", s.start)
            let to: String = String(format: "%.1f", s.start + s.duration)
            return korean ? "장면 \(i + 1) (\(from)–\(to)초): \(s.summaryKorean)" : "Shot \(i + 1) (\(from)–\(to) s): \(s.summary)"
        }
    }

    /// Subtitles in SubRip format.
    func srt() -> String {
        var lines: [TimedText] = narration
        if lines.isEmpty { lines = overlays.filter { $0.kind == .subtitle }.map { TimedText(start: $0.start, end: $0.end, text: $0.text) } }
        var out = ""
        for (i, l) in lines.enumerated() {
            out += "\(i + 1)\n\(Self.srtTime(l.start)) --> \(Self.srtTime(l.end))\n\(l.text)\n\n"
        }
        return out
    }

    static func srtTime(_ t: Double) -> String {
        let ms: Int = Int((t * 1000).rounded())
        let h: Int = ms / 3_600_000
        let m: Int = (ms / 60_000) % 60
        let s: Int = (ms / 1000) % 60
        let f: Int = ms % 1000
        return String(format: "%02d:%02d:%02d,%03d", h, m, s, f)
    }
}

/// One continuous shot.
struct VideoShot: Codable, Equatable {
    enum Transition: String, Codable { case cut, fade, flash, iris }

    var start: Double
    var duration: Double
    /// Story beat ("intro", "action", "climax", "ending", "scenery") — used for wording.
    var beat: String
    var setting: String
    var timeOfDay: String
    var weather: String
    var camera: CameraPlan
    var actors: [ActorTrack]
    var effects: [ShotEffect]
    var transitionIn: Transition
    var summary: String
    var summaryKorean: String
    /// Varies the scenery between shots of the same place.
    var sceneSeed: UInt64

    /// The actor the camera keeps in view.
    var focus: ActorTrack? { actors.first { $0.id == camera.focus } ?? actors.first }
}

/// How the camera moves through a shot. Values are in world units (metres) and degrees.
struct CameraPlan: Codable, Equatable {
    var move: String
    /// Actor the camera frames (nil = the scene).
    var focus: Int?
    /// Distance from the target at the start and end of the shot.
    var distanceFrom: Double
    var distanceTo: Double
    /// Horizontal angle around the target (0 = in front, looking towards -z), start and end.
    var yawFrom: Double
    var yawTo: Double
    /// Vertical angle (positive looks down on the scene), start and end.
    var pitchFrom: Double
    var pitchTo: Double
    /// Where the camera looks, start and end: a point in the scene, or an offset from the
    /// focus actor when there is one (room ahead of a runner, a little above a flyer).
    var targetFrom: P3
    var targetTo: P3
    /// Vertical field of view in degrees.
    var fov: Double
    var ease: Ease
    /// Hand-held wobble (0…1).
    var shake: Double
}

/// A character or thing moving through a shot.
struct ActorTrack: Codable, Equatable {
    var id: Int
    var kind: String
    /// Main colour as "#RRGGBB".
    var color: String
    /// Secondary colour (belly, clothes, trim).
    var accent: String
    var scale: Double
    var action: String
    var keys: [MotionKey]
    /// Shifts the gait so a group does not move in lockstep.
    var phaseOffset: Double
    /// Seconds from the shot start when it appears and leaves (outside: hidden).
    var appear: Double
    var leave: Double
    /// A last action from `finaleAt` on (a jump of joy after the catch, falling asleep).
    var finale: String?
    var finaleAt: Double = 1e9
    /// Cumulative path length at each key (for gait phase), filled by `prepared()`.
    var arc: [Double] = []

    /// The action at shot time `t`.
    func action(at t: Double) -> String {
        if let f = finale, t >= finaleAt { return f }
        return action
    }

    /// Precompute path lengths.
    func prepared() -> ActorTrack {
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
}

struct MotionKey: Codable, Equatable {
    var t: Double
    var position: P3
    /// Easing of the segment that ends at this key.
    var ease: Ease = .linear

    init(_ t: Double, _ position: P3, _ ease: Ease = .linear) {
        self.t = t
        self.position = position
        self.ease = ease
    }
}

/// Fireworks, sparkles, smoke, splashes and the weather.
struct ShotEffect: Codable, Equatable {
    var kind: String
    var start: Double
    var duration: Double
    var position: P3
    var intensity: Double
    var color: String?
}

struct TimedText: Codable, Equatable {
    var start: Double
    var end: Double
    var text: String
}

struct TextOverlay: Codable, Equatable {
    enum Kind: String, Codable { case title, caption, subtitle, credit }
    var kind: Kind
    var start: Double
    var end: Double
    var text: String

    /// Fade in and out over 0.4 s (0…1).
    func opacity(at t: Double) -> Double {
        guard t >= start && t <= end else { return 0 }
        let fadeLength: Double = Swift.min(0.4, (end - start) / 3)
        let a: Double = Swift.min((t - start) / fadeLength, (end - t) / fadeLength)
        return a.clamped(0, 1)
    }
}

/// What the music should be: generated by `VideoSoundtrack`.
struct MusicSpec: Codable, Equatable {
    var mood: String
    /// "chiptune", "orchestral", "piano", "pop", "cinematic", "playful", "electronic", "lofi", "rock", "jazz", "acoustic".
    var genre: String
    var tempo: Double
    /// MIDI note of the key's root (60 = middle C).
    var root: Int
    var minor: Bool
    /// Chord roots as scale degrees (0-based), one per bar.
    var progression: [Int]
    var seed: UInt64
}

/// A sound effect or ambience at a time.
struct SoundCue: Codable, Equatable {
    var time: Double
    var kind: String
    var duration: Double
    var gain: Double
    /// -1 (left) … 1 (right).
    var pan: Double
}
