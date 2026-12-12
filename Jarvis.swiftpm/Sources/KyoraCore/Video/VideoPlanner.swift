import Foundation

/// Words a language model wrote for the video (a title and one narration line per shot).
/// Optional: without it the planner writes its own.
public struct VideoScript: Codable, Equatable {
    public var title: String?
    public var lines: [String]

    public init(title: String? = nil, lines: [String]) {
        self.title = title
        self.lines = lines
    }
}

/// Turns a brief into a plan: who is in the video, where, the story beats and their shots,
/// each character's path, the camera, effects, narration, titles, music and sound cues.
/// Deterministic: the same brief (and seed) always gives the same plan.
public enum VideoPlanner {
    public struct Member {
        public var id: Int
        public var kind: String
        public var color: String
        public var accent: String
        public var scale: Double
        public var target: Bool

        public init(id: Int, kind: String, color: String, accent: String, scale: Double, target: Bool) {
            self.id = id
            self.kind = kind
            self.color = color
            self.accent = accent
            self.scale = scale
            self.target = target
        }
    }

    public struct Beat {
        public var name: String
        public var fraction: Double
        public var camera: String

        public init(name: String, fraction: Double, camera: String) {
            self.name = name
            self.fraction = fraction
            self.camera = camera
        }
    }

    public static func plan(_ brief: VideoBrief, script: VideoScript? = nil) -> VideoPlan {
        var rng = VideoRandom(brief.seed)
        let size = brief.pixelSize
        var b: VideoBrief = brief
        if b.actors.isEmpty && b.setting.isEmpty { fillEmpty(&b) }
        let cast: [Member] = castList(b, rng: &rng)
        let action: String = resolvedAction(b, cast: cast)
        let setting: String = resolvedSetting(b, cast: cast, action: action)
        let time: String = resolvedTime(b)
        let weather: String = b.weather.isEmpty ? "clear" : b.weather
        let mood: String = resolvedMood(b, action: action)
        let duration: Double = b.seconds.clamped(2, VideoBrief.maxSeconds)
        let beats: [Beat] = self.beats(action: cast.isEmpty ? "scenery" : action, duration: duration, story: b.story || b.narration)

        var shots: [VideoShot] = []
        var start: Double = 0
        for (i, beat) in beats.enumerated() {
            let length: Double = i == beats.count - 1 ? duration - start : (duration * beat.fraction * 100).rounded() / 100
            var shotSetting: String = setting
            if action == "launch" {
                // Lift-off happens on the ground; only the last beat is out in space.
                if beat.name == "space" { shotSetting = "space" } else if setting == "space" { shotSetting = "desert" }
            }
            let shot: VideoShot = makeShot(beat: beat, index: i, start: start, duration: length, brief: b, cast: cast, action: action,
                                           setting: shotSetting, time: time, weather: weather, rng: &rng)
            shots.append(shot)
            start += length
        }

        let title: String = script?.title ?? b.title ?? generatedTitle(b, cast: cast, action: action, setting: setting)
        let narration: [TimedText] = (b.narration || b.captions) ? narrationLines(b, shots: shots, cast: cast, action: action, setting: setting,
                                                                                    time: time, script: script, rng: &rng) : []
        var overlays: [TextOverlay] = []
        let showTitle: Bool = b.title != nil || b.story || script?.title != nil
        if showTitle {
            overlays.append(TextOverlay(kind: .title, start: 0.25, end: Swift.min(3.2, duration * 0.45), text: title))
        }
        if let caption = b.caption {
            let from: Double = showTitle ? Swift.min(3.4, duration * 0.5) : Swift.min(0.6, duration * 0.1)
            overlays.append(TextOverlay(kind: .caption, start: from, end: duration - 0.2, text: caption))
        }
        if b.captions {
            for line in narration { overlays.append(TextOverlay(kind: .subtitle, start: line.start, end: line.end, text: line.text)) }
        }
        let spoken: [TimedText] = b.narration ? narration : []
        let music: MusicSpec? = b.music ? musicSpec(b, mood: mood, rng: &rng) : nil
        let sounds: [SoundCue] = b.soundEffects ? soundCues(shots: shots, setting: setting, weather: weather, time: time, rng: &rng) : []
        return VideoPlan(brief: b, style: b.style, width: size.width, height: size.height, fps: b.fps, duration: duration, title: title,
                         shots: shots, narration: spoken, overlays: overlays, music: music, sounds: sounds, seed: b.seed)
    }

    // MARK: Who, what, where

    /// A request with no subject and no place still gets a pleasant default per style.
    public static func fillEmpty(_ b: inout VideoBrief) {
        switch b.style {
        case .hd2D:
            b.actors = [VideoBrief.Actor(kind: "knight")]
            b.setting = "village"
            if b.actions.isEmpty { b.actions = ["explore"] }
        case .pixel2D:
            b.actors = [VideoBrief.Actor(kind: "knight")]
            b.setting = "meadow"
            if b.actions.isEmpty { b.actions = ["run"] }
        case .flat2D:
            b.actors = [VideoBrief.Actor(kind: "cat")]
            b.setting = "meadow"
            if b.actions.isEmpty { b.actions = ["play"] }
        case .toon3D:
            b.actors = [VideoBrief.Actor(kind: "robot")]
            b.setting = "meadow"
            if b.actions.isEmpty { b.actions = ["dance"] }
        case .realistic:
            b.setting = "mountains"
            if b.timeOfDay.isEmpty { b.timeOfDay = "sunset" }
        }
    }

    public static let defaultColors: [String: [String]] = [
        "cat": ["orange", "gray", "black", "white"], "dog": ["brown", "gold", "beige", "white"], "bird": ["blue", "red", "yellow"],
        "fish": ["orange", "gold", "cyan"], "whale": ["navy", "blue"], "dolphin": ["gray", "silver"], "shark": ["gray"],
        "rabbit": ["white", "beige", "gray"], "fox": ["orange"], "bear": ["brown"], "penguin": ["black"], "frog": ["green", "lime"],
        "butterfly": ["purple", "yellow", "cyan", "orange"], "turtle": ["green", "darkgreen"], "horse": ["brown", "white", "black"],
        "unicorn": ["white"], "dinosaur": ["green", "lime", "orange"], "dragon": ["red", "green", "purple"], "slime": ["lime", "cyan", "pink"],
        "monster": ["purple", "green"], "ghost": ["white"], "robot": ["silver", "blue", "white"], "astronaut": ["white"],
        "knight": ["silver"], "wizard": ["purple", "navy"], "princess": ["pink", "purple"], "ninja": ["black", "navy"],
        "girl": ["pink", "purple", "red"], "boy": ["blue", "green", "orange"], "people": ["blue", "red", "green"],
        "car": ["red", "blue", "yellow", "white"], "truck": ["red", "blue"], "bus": ["yellow"], "train": ["red", "blue"],
        "bicycle": ["blue", "red"], "motorcycle": ["black", "red"], "airplane": ["white"], "helicopter": ["yellow", "red"],
        "rocket": ["white"], "spaceship": ["silver", "white"], "boat": ["white", "red"], "submarine": ["yellow"], "balloon": ["red", "orange"],
        "ball": ["red", "blue", "yellow"], "kite": ["red", "yellow"], "star": ["gold"], "planet": ["blue"], "flower": ["pink", "red", "yellow"],
        "tree": ["green"], "house": ["beige"], "castle": ["gray"],
    ]

    public static let accents: [String: String] = [
        "cat": "white", "dog": "beige", "bird": "yellow", "fish": "white", "whale": "white", "dolphin": "white", "shark": "white",
        "rabbit": "pink", "fox": "white", "bear": "beige", "penguin": "white", "frog": "yellow", "butterfly": "black", "turtle": "brown",
        "horse": "black", "unicorn": "pink", "dinosaur": "yellow", "dragon": "gold", "slime": "white", "monster": "yellow", "ghost": "gray",
        "robot": "cyan", "astronaut": "gold", "knight": "blue", "wizard": "gold", "princess": "gold", "ninja": "red", "girl": "brown",
        "boy": "brown", "people": "beige", "car": "black", "truck": "silver", "bus": "black", "train": "gold", "bicycle": "black",
        "motorcycle": "silver", "airplane": "blue", "helicopter": "black", "rocket": "red", "spaceship": "cyan", "boat": "brown",
        "submarine": "gray", "balloon": "yellow", "ball": "white", "kite": "blue", "star": "white", "planet": "green", "flower": "yellow",
        "tree": "brown", "house": "red", "castle": "blue",
    ]

    public static func hex(_ name: String) -> String { VColor.named(name)?.hexString ?? name }

    /// Everyone in the video (counts expanded, at most eight on screen).
    public static func castList(_ b: VideoBrief, rng: inout VideoRandom) -> [Member] {
        var out: [Member] = []
        for a in b.actors {
            let options: [String] = defaultColors[a.kind] ?? ["blue"]
            let base: String = a.color ?? rng.pick(options)
            let n: Int = Swift.min(a.count, 8 - out.count)
            for k in 0..<Swift.max(n, 0) {
                // Groups vary a little in colour and size.
                var color: String = base
                if a.color == nil && k > 0 && options.count > 1 { color = options[(options.firstIndex(of: base) ?? 0 + k) % options.count] }
                let jitter: Double = k == 0 ? 1 : rng.range(0.85, 1.1)
                out.append(Member(id: out.count, kind: a.kind, color: hex(color), accent: hex(accents[a.kind] ?? "white"),
                                  scale: a.size * jitter, target: a.target))
            }
        }
        return out
    }

    /// The main action: what was asked, or each kind's natural way of moving.
    public static func resolvedAction(_ b: VideoBrief, cast: [Member]) -> String {
        let lead: String = cast.first { !$0.target }?.kind ?? cast.first?.kind ?? ""
        var a: String = b.action
        if a.isEmpty { a = naturalAction(lead) }
        // Vehicles drive rather than run; things that cannot walk move their own way.
        if (a == "run" || a == "walk") && ["car", "truck", "bus", "train", "bicycle", "motorcycle"].contains(lead) { a = "drive" }
        if (a == "run" || a == "walk" || a == "drive") && lead == "boat" { a = "sail" }
        if (a == "run" || a == "walk") && VideoVocabulary.swimmers.contains(lead) { a = "swim" }
        if a == "chase" && cast.count < 2 { a = VideoVocabulary.vehicles.contains(lead) ? "drive" : "run" }
        if a == "race" && cast.count < 2 { a = VideoVocabulary.vehicles.contains(lead) ? "drive" : "run" }
        if a == "fight" && cast.count < 2 { a = "dance" }
        if a == "orbit" && cast.count < 2 { a = "fly" }
        return a
    }

    public static func naturalAction(_ kind: String) -> String {
        switch kind {
        case "": return "idle"
        case "rocket": return "launch"
        case "car", "truck", "bus", "train", "bicycle", "motorcycle": return "drive"
        case "boat": return "sail"
        case "balloon", "ghost": return "float"
        case "ball", "slime", "frog", "rabbit": return "jump"
        case "planet": return "spin"
        case "flower", "tree": return "grow"
        case "house", "castle": return "idle"
        case "star": return "fly"
        default:
            if VideoVocabulary.flyers.contains(kind) { return "fly" }
            if VideoVocabulary.swimmers.contains(kind) { return "swim" }
            return "walk"
        }
    }

    public static func resolvedSetting(_ b: VideoBrief, cast: [Member], action: String) -> String {
        if !b.setting.isEmpty { return b.setting }
        let kinds: [String] = cast.map(\.kind)
        func has(_ k: String) -> Bool { kinds.contains(k) }
        if kinds.contains(where: { VideoVocabulary.swimmers.contains($0) }) || action == "swim" { return "underwater" }
        if has("boat") || action == "sail" { return "ocean" }
        if has("spaceship") || has("astronaut") || has("planet") || has("star") || action == "orbit" { return "space" }
        if has("rocket") { return "meadow" }
        if has("car") || has("motorcycle") || has("truck") || has("bus") || action == "race" && kinds.contains(where: { VideoVocabulary.vehicles.contains($0) }) { return "road" }
        if has("airplane") || has("helicopter") || has("balloon") || has("kite") { return "sky" }
        if has("penguin") { return "snow" }
        if has("dinosaur") { return "forest" }
        if has("dragon") { return "mountains" }
        if has("knight") || has("princess") || has("wizard") { return "castle" }
        if has("ghost") { return "castle" }
        if has("robot") { return "city" }
        if has("slime") || has("monster") { return "meadow" }
        if has("castle") { return "castle" }
        if has("house") { return "village" }
        if action == "explode" { return "city" }
        if has("bird") || has("butterfly") { return "meadow" }
        return "meadow"
    }

    public static func resolvedTime(_ b: VideoBrief) -> String {
        if !b.timeOfDay.isEmpty { return b.timeOfDay }
        switch b.mood {
        case "scary": return "night"
        case "romantic": return "sunset"
        case "mysterious": return "night"
        case "sad": return "sunset"
        default: break
        }
        if b.action == "explode" { return "night" }
        if b.actors.contains(where: { $0.kind == "ghost" || $0.kind == "star" }) { return "night" }
        return "day"
    }

    public static func resolvedMood(_ b: VideoBrief, action: String) -> String {
        if !b.mood.isEmpty { return b.mood }
        switch action {
        case "chase", "race", "drive": return "energetic"
        case "fight", "launch", "explode": return "epic"
        case "sleep", "float", "swim", "sail", "grow": return "calm"
        case "dance", "jump", "play": return "happy"
        case "explore", "fly", "orbit": return "mysterious"
        default: return "happy"
        }
    }

    // MARK: Story beats

    /// The story's beats for the action, stretched to the length (longer videos repeat the
    /// middle beat from new angles so no shot drags on).
    public static func beats(action: String, duration: Double, story: Bool) -> [Beat] {
        var arc: [Beat]
        switch action {
        case "chase": arc = [Beat(name: "notice", fraction: 0.3, camera: "wide"), Beat(name: "chase", fraction: 0.45, camera: "follow"),
                             Beat(name: "catch", fraction: 0.25, camera: "close")]
        case "race": arc = [Beat(name: "start", fraction: 0.25, camera: "side"), Beat(name: "race", fraction: 0.5, camera: "follow"),
                            Beat(name: "finish", fraction: 0.25, camera: "wide")]
        case "fight": arc = [Beat(name: "faceoff", fraction: 0.3, camera: "wide"), Beat(name: "clash", fraction: 0.45, camera: "orbit"),
                             Beat(name: "victory", fraction: 0.25, camera: "close")]
        case "launch": arc = [Beat(name: "ignition", fraction: 0.4, camera: "low"), Beat(name: "ascent", fraction: 0.35, camera: "follow"),
                              Beat(name: "space", fraction: 0.25, camera: "wide")]
        case "explode": arc = [Beat(name: "buildup", fraction: 0.3, camera: "wide"), Beat(name: "bursts", fraction: 0.7, camera: "crane")]
        case "dance": arc = [Beat(name: "groove", fraction: 0.45, camera: "orbit"), Beat(name: "closeup", fraction: 0.3, camera: "close"),
                             Beat(name: "finale", fraction: 0.25, camera: "wide")]
        case "grow", "sleep", "spin", "idle", "eat", "wave":
            arc = [Beat(name: "moment", fraction: 1, camera: action == "idle" ? "orbit" : "dollyIn")]
        case "scenery": arc = [Beat(name: "establish", fraction: 0.55, camera: "flyover"), Beat(name: "vista", fraction: 0.45, camera: "pan")]
        case "orbit": arc = [Beat(name: "orbit", fraction: 0.55, camera: "wide"), Beat(name: "closeup", fraction: 0.45, camera: "follow")]
        case "swim", "float", "sail": arc = [Beat(name: "glide", fraction: 0.5, camera: "wide"), Beat(name: "follow", fraction: 0.5, camera: "follow")]
        default: arc = [Beat(name: "enter", fraction: 0.35, camera: "wide"), Beat(name: "journey", fraction: 0.4, camera: "follow"),
                        Beat(name: "arrive", fraction: 0.25, camera: "close")]
        }
        // Very short clips: the heart of the action in one shot.
        if duration < 4.5 && arc.count > 1 {
            let middle: Beat = arc[arc.count / 2]
            return [Beat(name: middle.name, fraction: 1, camera: middle.camera)]
        }
        // Long clips: shots of about 3–6 seconds (longer with narration, which needs time to speak).
        let ideal: Double = story ? 5.5 : 4.0
        let wanted: Int = Swift.max(arc.count, Int((duration / ideal).rounded()))
        if wanted > arc.count {
            let middleIndex: Int = arc.count > 2 ? 1 : arc.count - 1
            let middle: Beat = arc[middleIndex]
            let extra: Int = wanted - arc.count
            let cameras: [String] = ["side", "follow", "orbit", "close", "wide", "low", "flyover"]
            var inserted: [Beat] = []
            for k in 0..<extra { inserted.append(Beat(name: middle.name, fraction: 0, camera: cameras[k % cameras.count])) }
            arc.insert(contentsOf: inserted, at: middleIndex + 1)
            let share: Double = 1 / Double(arc.count)
            for i in arc.indices { arc[i].fraction = share }
        }
        return arc
    }

    // MARK: Shots

    public static func makeShot(beat: Beat, index: Int, start: Double, duration: Double, brief b: VideoBrief, cast: [Member], action: String,
                         setting: String, time: String, weather: String, rng: inout VideoRandom) -> VideoShot {
        let speed: Double = b.speed
        var tracks: [ActorTrack] = choreograph(beat: beat.name, action: action, cast: cast, duration: duration, speed: speed,
                                               setting: setting, rng: &rng)
        tracks += extras(setting: setting, time: time, duration: duration, startID: 100, rng: &rng)
        tracks = tracks.map { $0.prepared() }
        var effects: [ShotEffect] = actionEffects(beat: beat.name, action: action, tracks: tracks, duration: duration, rng: &rng)
        effects += ambientEffects(setting: setting, time: time, weather: weather, duration: duration, rng: &rng)
        let move: String = !b.camera.isEmpty && (index == 0 || beat.camera == "follow" || beat.camera == "orbit") ? b.camera : beat.camera
        let camera: CameraPlan = cameraPlan(move: move, beat: beat.name, tracks: tracks, duration: duration, style: b.style,
                                            setting: setting, rng: &rng)
        var transition: VideoShot.Transition = index == 0 ? .fade : .cut
        if index > 0 && (beat.name == "space" || beat.name == "catch" || beat.name == "victory") { transition = .flash }
        if index > 0 && b.style == .flat2D && (beat.name == "arrive" || beat.name == "finale") { transition = .iris }
        let words = summary(beat: beat.name, cast: cast, action: action, setting: setting, time: time, move: move)
        return VideoShot(start: start, duration: Swift.max(duration, 0.5), beat: beat.name, setting: setting, timeOfDay: time,
                         weather: weather, camera: camera, actors: tracks, effects: effects, transitionIn: transition,
                         summary: words.en, summaryKorean: words.ko, sceneSeed: b.seed &+ UInt64(index) &* 0x9E37_79B9)
    }

    /// Paths for everyone in the shot.
    public static func choreograph(beat: String, action: String, cast: [Member], duration d: Double, speed: Double, setting: String,
                            rng: inout VideoRandom) -> [ActorTrack] {
        guard !cast.isEmpty else { return [] }
        let leads: [Member] = cast.filter { !$0.target }
        let targets: [Member] = cast.filter { $0.target }
        let lead: Member = leads.first ?? cast[0]
        let info: VideoKinds.Info = VideoKinds.info(lead.kind)
        let walk: Double = Swift.max(info.walkSpeed * lead.scale, 0.2) * speed
        let run: Double = walk * 2.2
        let air: Double = flightHeight(lead.kind, setting: setting)
        var out: [ActorTrack] = []

        func track(_ m: Member, _ act: String, _ keys: [MotionKey], appear: Double = 0, finale: String? = nil, finaleAt: Double = 1e9) -> ActorTrack {
            ActorTrack(id: m.id, kind: m.kind, color: m.color, accent: m.accent, scale: m.scale, action: act, keys: keys,
                       phaseOffset: Double(m.id) * 0.37, appear: appear, leave: d + 1, finale: finale, finaleAt: finaleAt)
        }
        /// Side-by-side offsets for groups.
        func lane(_ k: Int) -> Double { k == 0 ? 0 : (k % 2 == 1 ? -1 : 1) * Double((k + 1) / 2) * 0.9 }
        func group(_ members: [Member], _ act: String, from: P3, to: P3, ease: Ease = .linear, finale: String? = nil, finaleAt: Double = 1e9) {
            for (k, m) in members.enumerated() {
                let size: Double = Swift.max(VideoKinds.info(m.kind).length * m.scale, 0.3)
                let offset = P3(-Double(k) * size * 0.9, 0, lane(k) * size)
                out.append(track(m, act, [MotionKey(0, from.plus(offset)), MotionKey(d, to.plus(offset), ease)], finale: finale, finaleAt: finaleAt))
            }
        }

        switch action {
        case "chase":
            let gap: Double = Swift.max(info.length * lead.scale * 2.5, 1.0)
            let target: Member = targets.first ?? cast[cast.count - 1]
            let targetSpeed: Double = run * 0.95
            let targetAct: String = target.kind == "ball" ? "roll" : naturalAction(target.kind) == "fly" ? "fly" : "run"
            let targetY: Double = VideoVocabulary.flyers.contains(target.kind) ? air * 0.4 : 0
            switch beat {
            case "notice":
                let tx: Double = gap * 0.8
                let stop: Double = d * 0.55
                out.append(track(lead, "walk", [MotionKey(0, P3(-gap * 1.6, 0, 0)), MotionKey(stop, P3(-gap * 0.5, 0, 0), .easeOut), MotionKey(d, P3(-gap * 0.35, 0, 0), .easeIn)]))
                out.append(track(target, targetAct, [MotionKey(0, P3(tx, targetY, 0)), MotionKey(d * 0.7, P3(tx, targetY, 0)), MotionKey(d, P3(tx + targetSpeed * d * 0.3, targetY, 0.2), .easeIn)]))
            case "catch":
                let meet: Double = d * 0.62
                let endX: Double = run * meet * 0.9
                out.append(track(lead, "run", [MotionKey(0, P3(-gap, 0, 0)), MotionKey(meet, P3(endX - info.length * lead.scale * 0.6, 0, 0), .easeOut)],
                                 finale: "jump", finaleAt: meet + 0.15))
                out.append(track(target, targetAct, [MotionKey(0, P3(0, targetY, 0)), MotionKey(meet, P3(endX, targetY, 0), .easeOut)],
                                 finale: target.kind == "ball" ? "idle" : "sleep", finaleAt: meet + 0.2))
            default:
                // The chase itself: zig-zags so it never looks like a conveyor belt.
                var leadKeys: [MotionKey] = []
                var targetKeys: [MotionKey] = []
                let steps: Int = Swift.max(2, Int(d / 0.6))
                for s in 0...steps {
                    let t: Double = d * Double(s) / Double(steps)
                    let wiggle: Double = sin(Double(s) * 1.7 + Double(lead.id)) * 0.6
                    targetKeys.append(MotionKey(t, P3(t * targetSpeed, targetY + (targetY > 0 ? wiggle * 0.3 : 0), wiggle), .smooth))
                    let lag: Double = gap * (1 - 0.35 * Double(s) / Double(steps))
                    let leadWiggle: Double = sin(Double(s) * 1.7 + Double(lead.id) - 0.8) * 0.5
                    leadKeys.append(MotionKey(t, P3(t * targetSpeed - lag, 0, leadWiggle), .smooth))
                }
                out.append(track(lead, "chase", leadKeys))
                out.append(track(target, targetAct, targetKeys))
            }
            // Others in the cast tag along.
            for (k, m) in cast.enumerated() where m.id != lead.id && m.id != target.id {
                let followerKeys: [MotionKey] = out[0].keys.map { MotionKey($0.t, $0.position.plus(P3(-1.2 * Double(k), 0, lane(k))), $0.ease) }
                out.append(track(m, "run", followerKeys))
            }
        case "race":
            let racers: [Member] = cast
            let line: Double = run * d
            for (k, m) in racers.enumerated() {
                let z: Double = (Double(k) - Double(racers.count - 1) / 2) * Swift.max(VideoKinds.info(m.kind).length * m.scale * 0.6, 1.0)
                let pace: Double = 1 + (k == 0 ? 0.08 : -0.03 * Double(k))
                let act: String = VideoVocabulary.vehicles.contains(m.kind) ? "drive" : "run"
                switch beat {
                case "start":
                    out.append(track(m, act, [MotionKey(0, P3(0, 0, z)), MotionKey(d * 0.55, P3(0, 0, z)), MotionKey(d, P3(run * d * 0.35 * pace, 0, z), .easeIn)]))
                case "finish":
                    out.append(track(m, act, [MotionKey(0, P3(-line * 0.3, 0, z)), MotionKey(d, P3(line * 0.7 * pace, 0, z))],
                                     finale: k == 0 ? (act == "drive" ? nil : "jump") : nil, finaleAt: d * 0.8))
                default:
                    var keys: [MotionKey] = []
                    let steps: Int = Swift.max(2, Int(d / 0.8))
                    for s in 0...steps {
                        let t: Double = d * Double(s) / Double(steps)
                        let surge: Double = sin(Double(s) * 0.9 + Double(k) * 2.1) * 0.6
                        keys.append(MotionKey(t, P3(t * run * pace + surge, 0, z), .smooth))
                    }
                    out.append(track(m, act, keys))
                }
            }
        case "fight":
            let a: Member = lead
            let other: Member = targets.first ?? cast[cast.count - 1]
            let reach: Double = Swift.max(VideoKinds.info(a.kind).length * a.scale, VideoKinds.info(other.kind).length * other.scale) * 0.9 + 0.6
            switch beat {
            case "faceoff":
                out.append(track(a, "walk", [MotionKey(0, P3(-reach * 2.2, 0, 0)), MotionKey(d * 0.7, P3(-reach * 1.2, 0, 0), .easeOut), MotionKey(d, P3(-reach * 1.2, 0, 0))]))
                out.append(track(other, "walk", [MotionKey(0, P3(reach * 2.2, 0, 0)), MotionKey(d * 0.7, P3(reach * 1.2, 0, 0), .easeOut), MotionKey(d, P3(reach * 1.2, 0, 0))]))
            case "victory":
                out.append(track(a, "fight", [MotionKey(0, P3(-reach * 0.6, 0, 0)), MotionKey(d * 0.3, P3(-reach * 0.1, 0, 0), .easeIn), MotionKey(d, P3(-reach * 0.2, 0, 0), .easeOut)],
                                 finale: "jump", finaleAt: d * 0.45))
                out.append(track(other, "fight", [MotionKey(0, P3(reach * 0.6, 0, 0)), MotionKey(d * 0.3, P3(reach * 0.5, 0, 0)), MotionKey(d * 0.6, P3(reach * 2.6, 0, 0), .easeOut), MotionKey(d, P3(reach * 2.8, 0, 0))],
                                 finale: "sleep", finaleAt: d * 0.62))
            default:
                // Lunges back and forth; they meet every ~0.8 s.
                var aKeys: [MotionKey] = []
                var oKeys: [MotionKey] = []
                let steps: Int = Swift.max(2, Int(d / 0.4))
                for s in 0...steps {
                    let t: Double = d * Double(s) / Double(steps)
                    let inward: Bool = s % 2 == 1
                    let drift: Double = sin(t * 0.7) * 0.6
                    aKeys.append(MotionKey(t, P3(drift - (inward ? reach * 0.45 : reach * 1.1), 0, sin(t * 1.3) * 0.4), inward ? .easeIn : .easeOut))
                    oKeys.append(MotionKey(t, P3(drift + (inward ? reach * 0.45 : reach * 1.1), 0, sin(t * 1.3) * 0.4), inward ? .easeIn : .easeOut))
                }
                out.append(track(a, "fight", aKeys))
                out.append(track(other, "fight", oKeys))
            }
        case "launch":
            switch beat {
            case "ignition":
                let lift: Double = d * 0.6
                out.append(track(lead, "launch", [MotionKey(0, P3(0, 0, 0)), MotionKey(lift, P3(0, 0, 0)), MotionKey(d, P3(0, info.height * lead.scale * 0.6, 0), .easeIn)]))
            case "space":
                out.append(track(lead, "fly", [MotionKey(0, P3(-info.height * 1.2, 0, 0)), MotionKey(d, P3(info.height * 1.0, info.height * 0.25, 0), .easeOut)]))
                out.append(ActorTrack(id: 90, kind: "planet", color: hex("blue"), accent: hex("green"), scale: 9, action: "spin",
                                      keys: [MotionKey(0, P3(0, -info.height * 5.5, -info.height * 6))], phaseOffset: 0, appear: 0, leave: d + 1))
            default:
                let climb: Double = Swift.max(walk, 8) * d * 2.4
                out.append(track(lead, "launch", [MotionKey(0, P3(0, info.height * 0.8, 0)), MotionKey(d, P3(climb * 0.05, climb, 0), .easeIn)]))
            }
        case "explode":
            // Fireworks over the place, watched by whoever is there.
            if !cast.isEmpty {
                for (k, m) in cast.enumerated() {
                    out.append(track(m, "idle", [MotionKey(0, P3(-1.5 + Double(k) * 1.0, 0, 2.5))]))
                }
            }
        case "dance":
            for (k, m) in cast.enumerated() {
                let x: Double = (Double(k) - Double(cast.count - 1) / 2) * Swift.max(VideoKinds.info(m.kind).length * m.scale * 1.6, 0.9)
                let sway: Double = beat == "finale" ? 0.4 : 0.15
                out.append(track(m, "dance", [MotionKey(0, P3(x - sway, 0, 0)), MotionKey(d * 0.5, P3(x + sway, 0, 0.2), .smooth), MotionKey(d, P3(x - sway, 0, 0), .smooth)],
                                 finale: beat == "finale" ? "jump" : nil, finaleAt: d * 0.7))
            }
        case "orbit":
            let center: Member = targets.first ?? cast[cast.count - 1]
            let centerSize: Double = VideoKinds.info(center.kind).length * center.scale
            let radius: Double = centerSize * 0.7 + 2.5 * Swift.max(lead.scale, 0.5)
            out.append(track(center, center.kind == "planet" ? "spin" : "float", [MotionKey(0, P3(0, air * 0.3, 0))]))
            var keys: [MotionKey] = []
            let revolutions: Double = beat == "closeup" ? 0.3 : 0.6
            let steps = 24
            for s in 0...steps {
                let t: Double = d * Double(s) / Double(steps)
                let angle: Double = revolutions * 2 * Double.pi * Double(s) / Double(steps) + (beat == "closeup" ? 1.2 : 0)
                keys.append(MotionKey(t, P3(cos(angle) * radius, air * 0.3 + sin(angle * 2) * 0.3, sin(angle) * radius), .linear))
            }
            out.append(track(lead, "orbit", keys))
        case "fly", "float":
            let span: Double = (action == "float" ? walk : Swift.max(walk, 1.5)) * d
            for (k, m) in cast.enumerated() {
                var keys: [MotionKey] = []
                let steps = 8
                let y0: Double = flightHeight(m.kind, setting: setting) + Double(k) * 0.4
                for s in 0...steps {
                    let t: Double = d * Double(s) / Double(steps)
                    let x: Double = -span / 2 + span * Double(s) / Double(steps) - Double(k) * 0.8
                    let rise: Double = sin(Double(s) * 0.8 + Double(k)) * Swift.max(y0 * 0.08, 0.15)
                    keys.append(MotionKey(t, P3(x, y0 + rise, cos(Double(s) * 0.6 + Double(k)) * 0.5 + lane(k)), .smooth))
                }
                out.append(track(m, action, keys))
            }
        case "swim", "sail":
            let span: Double = Swift.max(walk, 0.6) * d
            for (k, m) in cast.enumerated() {
                var keys: [MotionKey] = []
                let steps = 8
                let y0: Double = action == "sail" ? 0 : flightHeight(m.kind, setting: setting) + Double(k) * 0.35
                for s in 0...steps {
                    let t: Double = d * Double(s) / Double(steps)
                    let x: Double = -span / 2 + span * Double(s) / Double(steps) - Double(k) * VideoKinds.info(m.kind).length * m.scale
                    let wave: Double = action == "sail" ? 0 : sin(Double(s) * 0.9 + Double(k)) * 0.25
                    keys.append(MotionKey(t, P3(x, y0 + wave, lane(k) * 0.8), .smooth))
                }
                out.append(track(m, action, keys))
            }
        case "drive":
            let span: Double = Swift.max(walk, 5) * d * (beat == "enter" ? 0.8 : 1)
            for (k, m) in cast.enumerated() {
                let z: Double = Double(k % 2) * -3.2
                let x0: Double = -span / 2 - Double(k) * VideoKinds.info(m.kind).length * m.scale * 1.4
                out.append(track(m, "drive", [MotionKey(0, P3(x0, 0, z)), MotionKey(d, P3(x0 + span, 0, z))]))
            }
        case "jump":
            let span: Double = Swift.max(walk, 0.6) * d
            group(cast, "jump", from: P3(-span / 2, 0, 0), to: P3(span / 2, 0, 0))
        case "grow":
            for (k, m) in cast.enumerated() {
                let x: Double = (Double(k) - Double(cast.count - 1) / 2) * 0.8
                var t = track(m, "grow", [MotionKey(0, P3(x, 0, 0))])
                t.appear = 0
                t.leave = d * 0.75
                out.append(t)
            }
        case "sleep", "eat", "spin", "idle", "wave", "play":
            for (k, m) in cast.enumerated() {
                let x: Double = (Double(k) - Double(cast.count - 1) / 2) * Swift.max(VideoKinds.info(m.kind).length * m.scale * 1.5, 0.8)
                if action == "play" {
                    // Playing: little runs back and forth with hops.
                    let r: Double = Swift.max(info.length * 1.5, 0.8)
                    out.append(track(m, "run", [MotionKey(0, P3(x - r, 0, 0)), MotionKey(d * 0.35, P3(x + r, 0, 0.3), .smooth), MotionKey(d * 0.7, P3(x - r * 0.5, 0, -0.3), .smooth), MotionKey(d, P3(x + r * 0.6, 0, 0), .smooth)],
                                     finale: "jump", finaleAt: d * 0.75))
                } else {
                    out.append(track(m, action, [MotionKey(0, P3(x, flightHeight(m.kind, setting: setting) * (VideoVocabulary.flyers.contains(m.kind) ? 1 : 0), 0))]))
                }
            }
        case "fall":
            group(cast, "fall", from: P3(0, air + 4, 0), to: P3(0, 0, 0), ease: .bounceOut)
        case "land":
            group(cast, "land", from: P3(-3, air + 3, 0), to: P3(0, 0, 0), ease: .easeOut)
        default:
            // Walking, running, exploring: across the place, with a pause to look around when exploring.
            let pace: Double = action == "run" ? run : walk
            let span: Double = pace * d
            switch beat {
            case "arrive":
                group(cast, action == "run" ? "run" : "walk", from: P3(-span * 0.6, 0, 0), to: P3(0, 0, 0), ease: .easeOut,
                      finale: "wave", finaleAt: d * 0.8)
            case "enter":
                group(cast, action == "run" ? "run" : "walk", from: P3(-span * 0.7, 0, 0.3), to: P3(span * 0.3, 0, -0.3))
            default:
                if action == "explore" {
                    for (k, m) in cast.enumerated() {
                        let o = P3(-Double(k) * 0.9, 0, lane(k))
                        out.append(track(m, "explore", [MotionKey(0, P3(-span / 2, 0, 0).plus(o)), MotionKey(d * 0.4, P3(-span * 0.05, 0, 0.4).plus(o), .smooth),
                                                         MotionKey(d * 0.6, P3(-span * 0.05, 0, 0.4).plus(o)), MotionKey(d, P3(span * 0.4, 0, -0.2).plus(o), .smooth)]))
                    }
                } else {
                    group(cast, action == "run" ? "run" : "walk", from: P3(-span / 2, 0, 0), to: P3(span / 2, 0, 0))
                }
            }
        }
        return out
    }

    /// Height above the ground where a kind usually moves.
    public static func flightHeight(_ kind: String, setting: String) -> Double {
        switch kind {
        case "bird", "butterfly": return 1.6
        case "airplane", "helicopter", "spaceship": return setting == "space" ? 0 : 14
        case "balloon": return 9
        case "kite": return 6
        case "star": return 12
        case "dragon": return 5
        case "ghost": return 0.4
        case "fish": return 1.2
        case "whale": return 3
        case "dolphin", "shark": return 2
        case "submarine": return 2.5
        case "turtle": return setting == "underwater" ? 1 : 0
        case "unicorn": return 1.5
        default: return setting == "space" ? 0.5 : 0
        }
    }

    /// A little life in the background: butterflies in meadows, birds in the sky, fish underwater.
    public static func extras(setting: String, time: String, duration d: Double, startID: Int, rng: inout VideoRandom) -> [ActorTrack] {
        var kind: String = ""
        var count = 0
        switch setting {
        case "meadow", "village": if time == "day" || time == "morning" { kind = "butterfly"; count = 2 }
        case "sky", "beach", "lake": if time != "night" { kind = "bird"; count = 3 }
        case "underwater": kind = "fish"; count = 4
        default: break
        }
        guard count > 0 else { return [] }
        var out: [ActorTrack] = []
        let colors: [String] = defaultColors[kind] ?? ["white"]
        for k in 0..<count {
            let y: Double = flightHeight(kind, setting: setting) + rng.range(0.5, 2.5) + (setting == "sky" ? 4 : 0)
            let z: Double = rng.range(-9, -4)
            let x0: Double = rng.range(-8, -3)
            let x1: Double = x0 + rng.range(4, 9) * (rng.chance(0.3) ? -1 : 1)
            let color: String = hex(colors[k % colors.count])
            let act: String = kind == "fish" ? "swim" : "fly"
            let keys: [MotionKey] = [MotionKey(0, P3(x0, y, z)), MotionKey(d / 2, P3((x0 + x1) / 2, y + rng.range(-0.6, 0.6), z + 0.8), .smooth),
                                     MotionKey(d, P3(x1, y, z), .smooth)]
            out.append(ActorTrack(id: startID + k, kind: kind, color: color, accent: hex(accents[kind] ?? "white"), scale: rng.range(0.7, 1.1),
                                  action: act, keys: keys, phaseOffset: rng.unit(), appear: 0, leave: d + 1))
        }
        return out
    }

    // MARK: Effects

    public static func actionEffects(beat: String, action: String, tracks: [ActorTrack], duration d: Double, rng: inout VideoRandom) -> [ShotEffect] {
        var out: [ShotEffect] = []
        let lead: ActorTrack? = tracks.first
        func at(_ track: ActorTrack?, _ t: Double, lift: Double = 1.1) -> P3 {
            guard let tr = track else { return P3(0, 1, 0) }
            let p: P3 = VideoMotion.position(tr, at: t)
            return P3(p.x, p.y + VideoKinds.height(tr) * lift, p.z)
        }
        switch (action, beat) {
        case ("chase", "notice"):
            out.append(ShotEffect(kind: "exclaim", start: d * 0.5, duration: 0.9, position: at(lead, d * 0.5), intensity: 1, color: nil))
        case ("chase", "catch"):
            let meet: Double = d * 0.62
            out.append(ShotEffect(kind: "sparkle", start: meet, duration: 1.2, position: at(lead, meet, lift: 0.6), intensity: 1, color: "#FFE066"))
            out.append(ShotEffect(kind: "hearts", start: meet + 0.2, duration: 1.4, position: at(lead, meet + 0.2), intensity: 1, color: "#FF6B8B"))
        case ("race", "finish"):
            out.append(ShotEffect(kind: "confetti", start: d * 0.75, duration: d * 0.25 + 0.5, position: at(lead, d * 0.75, lift: 2), intensity: 1, color: nil))
        case ("fight", "clash"):
            var t: Double = 0.4
            while t < d {
                let a: P3 = at(tracks.first, t, lift: 0.55)
                let b: P3 = tracks.count > 1 ? at(tracks[1], t, lift: 0.55) : a
                out.append(ShotEffect(kind: "spark", start: t, duration: 0.35, position: a.lerp(b, 0.5), intensity: 1, color: "#FFF2B0"))
                t += 0.8
            }
        case ("fight", "victory"):
            let hit: Double = d * 0.3
            let p: P3 = tracks.count > 1 ? at(tracks[1], hit, lift: 0.6) : at(lead, hit)
            out.append(ShotEffect(kind: "flash", start: hit, duration: 0.3, position: p, intensity: 1, color: nil))
            out.append(ShotEffect(kind: "spark", start: hit, duration: 0.5, position: p, intensity: 1.5, color: "#FFF2B0"))
            out.append(ShotEffect(kind: "sparkle", start: d * 0.5, duration: 1.0, position: at(lead, d * 0.5), intensity: 1, color: "#FFE066"))
        case ("launch", "ignition"):
            out.append(ShotEffect(kind: "smoke", start: d * 0.15, duration: d, position: P3(0, 0.2, 0), intensity: 1, color: "#E8E8E8"))
            out.append(ShotEffect(kind: "fire", start: d * 0.4, duration: d, position: P3(0, 0, 0), intensity: 1, color: "#FFB040"))
        case ("launch", "ascent"):
            out.append(ShotEffect(kind: "fire", start: 0, duration: d, position: P3(0, 0, 0), intensity: 1.3, color: "#FFB040"))
            out.append(ShotEffect(kind: "trail", start: 0, duration: d, position: P3(0, 0, 0), intensity: 1, color: "#F0F0F0"))
        case ("launch", "space"):
            out.append(ShotEffect(kind: "fire", start: 0, duration: d, position: P3(0, 0, 0), intensity: 0.6, color: "#9AD8FF"))
        case ("explode", _):
            var t: Double = beat == "buildup" ? d * 0.5 : 0.1
            let rate: Double = beat == "buildup" ? 0.9 : 0.42
            let palette: [String] = ["#FF5470", "#FFD166", "#06D6A0", "#4CC9F0", "#F72585", "#FFFFFF", "#B5179E"]
            while t < d - 0.2 {
                let p = P3(rng.range(-6, 6), rng.range(5, 10), rng.range(-6, -2))
                out.append(ShotEffect(kind: "firework", start: t, duration: 1.8, position: p, intensity: rng.range(0.7, 1.3), color: rng.pick(palette)))
                t += rate * rng.range(0.6, 1.4)
            }
        case ("dance", "finale"):
            out.append(ShotEffect(kind: "confetti", start: d * 0.6, duration: d * 0.4 + 0.5, position: at(lead, d * 0.6, lift: 2), intensity: 1, color: nil))
        case ("grow", _):
            out.append(ShotEffect(kind: "sparkle", start: d * 0.72, duration: 1.2, position: at(lead, d * 0.72, lift: 0.9), intensity: 1, color: "#FFF6A8"))
        case ("sleep", _):
            out.append(ShotEffect(kind: "zzz", start: 0.3, duration: d, position: at(lead, 0.3, lift: 1.0), intensity: 1, color: nil))
        case ("explore", "journey"):
            out.append(ShotEffect(kind: "question", start: d * 0.42, duration: 0.9, position: at(lead, d * 0.42), intensity: 1, color: nil))
        case (_, "arrive"):
            out.append(ShotEffect(kind: "sparkle", start: d * 0.75, duration: 1.0, position: at(lead, d * 0.75), intensity: 0.8, color: "#FFE066"))
        default:
            break
        }
        return out
    }

    public static func ambientEffects(setting: String, time: String, weather: String, duration d: Double, rng: inout VideoRandom) -> [ShotEffect] {
        var out: [ShotEffect] = []
        let whole: (String, Double) -> ShotEffect = { kind, intensity in
            ShotEffect(kind: kind, start: 0, duration: d, position: P3.zero, intensity: intensity, color: nil)
        }
        if weather == "rain" || weather == "storm" { out.append(whole("rain", weather == "storm" ? 1.4 : 1)) }
        if weather == "snow" { out.append(whole("snow", 1)) }
        if weather == "storm" {
            var t: Double = rng.range(0.6, 1.6)
            while t < d - 0.3 {
                out.append(ShotEffect(kind: "lightning", start: t, duration: 0.35, position: P3(rng.range(-6, 6), 12, -20), intensity: 1, color: nil))
                t += rng.range(2.2, 4.5)
            }
        }
        if setting == "underwater" { out.append(whole("bubbles", 1)) }
        if (setting == "forest" || setting == "meadow" || setting == "lake") && time == "night" { out.append(whole("fireflies", 1)) }
        if setting == "volcano" { out.append(whole("embers", 1)) }
        if setting == "dungeon" { out.append(whole("dust", 0.7)) }
        if (setting == "space" || time == "night") && weather != "rain" && weather != "storm" && setting != "underwater" && setting != "dungeon" && setting != "room" {
            var t: Double = rng.range(0.8, 2.5)
            while t < d - 0.8 {
                out.append(ShotEffect(kind: "shootingStar", start: t, duration: 0.8, position: P3(rng.range(-8, 4), rng.range(9, 14), -30), intensity: 1, color: nil))
                t += rng.range(3, 6)
            }
        }
        if (setting == "meadow" || setting == "village") && time != "night" && weather == "clear" { out.append(whole("petals", 0.5)) }
        if setting == "forest" && time != "night" { out.append(whole("leaves", 0.5)) }
        return out
    }

    // MARK: Camera

    public static func cameraPlan(move: String, beat: String, tracks: [ActorTrack], duration d: Double, style: VideoBrief.Style, setting: String,
                           rng: inout VideoRandom) -> CameraPlan {
        let main: [ActorTrack] = tracks.filter { $0.id < 90 }
        let fov: Double = style == .realistic ? 38 : 40
        let tanHalf: Double = tan(fov * Double.pi / 360)
        func distance(forViewHeight h: Double) -> Double { h / (2 * tanHalf) }

        // No characters: the place itself.
        guard let lead = main.first else {
            let base: Double = setting == "space" ? 40 : 30
            var c = CameraPlan(move: move, focus: nil, distanceFrom: base, distanceTo: base * 0.85, yawFrom: -10, yawTo: 10, pitchFrom: 12, pitchTo: 10,
                               targetFrom: P3(-6, 4, 0), targetTo: P3(6, 4, 0), fov: fov, ease: .smooth, shake: 0)
            if move == "flyover" {
                c.pitchFrom = 32
                c.pitchTo = 24
                c.targetFrom = P3(0, 2, 10)
                c.targetTo = P3(0, 2, -14)
                c.yawFrom = 0
                c.yawTo = 0
            }
            return c
        }
        let h: Double = Swift.max(VideoKinds.height(lead), 0.25)
        let len: Double = Swift.max(VideoKinds.info(lead.kind).length * lead.scale, 0.3)
        let subject: Double = Swift.max(h, len * 0.75)
        // How far everyone spreads during the shot (wide shots keep all of them in view).
        var minX: Double = .infinity
        var maxX: Double = -.infinity
        var minY: Double = .infinity
        var maxY: Double = -.infinity
        for tr in main {
            for k in tr.keys {
                minX = Swift.min(minX, k.position.x)
                maxX = Swift.max(maxX, k.position.x)
                minY = Swift.min(minY, k.position.y)
                maxY = Swift.max(maxY, k.position.y + VideoKinds.height(tr))
            }
        }
        let spreadX: Double = Swift.max(maxX - minX, len)
        let spreadY: Double = Swift.max(maxY - minY, h)
        let center = P3((minX + maxX) / 2, (minY + maxY) / 2, 0)
        let direction: Double = VideoMotion.overallDirection(lead).x >= 0 ? 1 : -1
        let close: Double = distance(forViewHeight: subject * 3.0)
        let medium: Double = distance(forViewHeight: subject * 5.0)
        var c = CameraPlan(move: move, focus: lead.id, distanceFrom: medium, distanceTo: medium, yawFrom: 18, yawTo: 18, pitchFrom: 10, pitchTo: 10,
                           targetFrom: P3(direction * subject * 0.6, 0, 0), targetTo: P3(direction * subject * 0.6, 0, 0), fov: fov, ease: .smooth, shake: 0)
        switch move {
        case "wide", "still":
            // Frame the whole shot from a fixed place.
            let aspect: Double = 16.0 / 9.0
            let neededHeight: Double = Swift.max(spreadY * 1.6, spreadX / aspect * 1.25, subject * 4)
            let dist: Double = distance(forViewHeight: neededHeight)
            c.focus = nil
            c.targetFrom = center
            c.targetTo = center.plus(P3(spreadX * 0.04 * direction, 0, 0))
            c.distanceFrom = dist * 1.05
            c.distanceTo = move == "still" ? dist * 1.05 : dist * 0.95
            c.yawFrom = move == "still" ? 12 : 20
            c.yawTo = move == "still" ? 12 : 12
            c.pitchFrom = 12
            c.pitchTo = 10
        case "side":
            c.yawFrom = 4
            c.yawTo = 0
            c.pitchFrom = 6
            c.pitchTo = 6
            c.distanceFrom = medium * 1.1
            c.distanceTo = medium * 1.1
        case "follow":
            c.yawFrom = 25 * direction
            c.yawTo = 10 * direction
            c.pitchFrom = 12
            c.pitchTo = 8
            c.distanceFrom = medium * 1.05
            c.distanceTo = medium * 0.9
        case "close", "dollyIn":
            c.distanceFrom = move == "dollyIn" ? medium * 1.3 : close * 1.25
            c.distanceTo = close
            c.yawFrom = -15 * direction
            c.yawTo = -5 * direction
            c.pitchFrom = 8
            c.pitchTo = 5
            c.targetFrom = P3(0, 0, 0)
            c.targetTo = P3(0, 0, 0)
        case "dollyOut":
            c.distanceFrom = close
            c.distanceTo = medium * 1.8
            c.pitchFrom = 6
            c.pitchTo = 16
        case "orbit":
            c.yawFrom = -40
            c.yawTo = 70
            c.pitchFrom = 14
            c.pitchTo = 10
            c.distanceFrom = medium
            c.distanceTo = medium * 0.95
            c.ease = .linear
            c.targetFrom = P3(0, 0, 0)
            c.targetTo = P3(0, 0, 0)
        case "low":
            c.pitchFrom = -6
            c.pitchTo = -2
            c.yawFrom = 14
            c.yawTo = 6
            c.distanceFrom = medium * 1.2
            c.distanceTo = medium * 1.1
            c.targetFrom = P3(0, h * 0.1, 0)
            c.targetTo = P3(0, h * 0.25, 0)
        case "crane":
            c.focus = nil
            c.targetFrom = center.plus(P3(0, 1.5, 0))
            c.targetTo = center.plus(P3(0, 6, -4))
            c.distanceFrom = Swift.max(medium, 12)
            c.distanceTo = Swift.max(medium, 12) * 1.25
            c.pitchFrom = 8
            c.pitchTo = -4
            c.yawFrom = 10
            c.yawTo = -6
        case "flyover":
            c.pitchFrom = 38
            c.pitchTo = 26
            c.yawFrom = 0
            c.yawTo = 15 * direction
            c.distanceFrom = medium * 1.8
            c.distanceTo = medium * 1.4
        case "pan":
            c.focus = nil
            c.targetFrom = center.plus(P3(-spreadX * 0.35, 0, 0))
            c.targetTo = center.plus(P3(spreadX * 0.35, 0, 0))
            c.distanceFrom = distance(forViewHeight: Swift.max(spreadY * 1.8, subject * 4.5))
            c.distanceTo = c.distanceFrom
            c.yawFrom = 6
            c.yawTo = 6
        case "shake":
            c.shake = 1
            c.yawFrom = 15 * direction
            c.yawTo = 5 * direction
        default:
            break
        }
        // A launching rocket: look up at it from the ground.
        if beat == "ignition" {
            c.focus = nil
            c.targetFrom = P3(0, h * 0.45, 0)
            c.targetTo = P3(0, h * 0.75, 0)
            c.distanceFrom = distance(forViewHeight: h * 1.8)
            c.distanceTo = distance(forViewHeight: h * 1.6)
            c.shake = 0.5
        }
        if beat == "ascent" {
            c.targetFrom = P3(0, -h * 0.2, 0)
            c.targetTo = P3(0, -h * 0.2, 0)
            c.distanceFrom = distance(forViewHeight: h * 2.2)
            c.distanceTo = distance(forViewHeight: h * 2.8)
            c.pitchFrom = -10
            c.pitchTo = -18
            c.shake = 0.35
        }
        if beat == "space" {
            c.focus = nil
            c.targetFrom = P3(0, 0, 0)
            c.targetTo = P3(h * 0.4, h * 0.1, 0)
            c.distanceFrom = distance(forViewHeight: h * 3.2)
            c.distanceTo = distance(forViewHeight: h * 3.0)
            c.pitchFrom = 4
            c.pitchTo = 2
        }
        if beat == "bursts" || beat == "buildup" {
            c.focus = nil
            c.targetFrom = P3(0, beat == "bursts" ? 5 : 3, -2)
            c.targetTo = P3(0, 7, -3)
            c.distanceFrom = 16
            c.distanceTo = 15
            c.pitchFrom = -4
            c.pitchTo = -8
        }
        _ = rng.unit()
        return c
    }

    // MARK: Words

    public static func name(_ kind: String, korean: Bool) -> String {
        korean ? (VideoVocabulary.koreanNames[kind] ?? kind) : (VideoVocabulary.englishNames[kind] ?? kind)
    }

    public static func summary(beat: String, cast: [Member], action: String, setting: String, time: String, move: String) -> (en: String, ko: String) {
        let lead: String = cast.first { !$0.target }?.kind ?? cast.first?.kind ?? ""
        let target: String = cast.first { $0.target }?.kind ?? ""
        let leadEN: String = lead.isEmpty ? "" : name(lead, korean: false)
        let leadKO: String = lead.isEmpty ? "" : name(lead, korean: true)
        let targetEN: String = target.isEmpty ? "" : name(target, korean: false)
        let targetKO: String = target.isEmpty ? "" : name(target, korean: true)
        let placeEN: String = name(setting, korean: false)
        let placeKO: String = name(setting, korean: true)
        let shotEN: String = cameraWords(move, korean: false)
        let shotKO: String = cameraWords(move, korean: true)
        var en: String
        var ko: String
        switch beat {
        case "notice":
            en = "the \(leadEN) spots the \(targetEN)"
            ko = "\(leadKO)\(KoreanParticles.subject(leadKO)) \(targetKO)\(KoreanParticles.object(targetKO)) 발견합니다"
        case "chase":
            en = "the \(leadEN) chases the \(targetEN)"
            ko = "\(leadKO)\(KoreanParticles.subject(leadKO)) \(targetKO)\(KoreanParticles.object(targetKO)) 쫓아갑니다"
        case "catch":
            en = "the \(leadEN) catches the \(targetEN)"
            ko = "\(leadKO)\(KoreanParticles.subject(leadKO)) \(targetKO)\(KoreanParticles.object(targetKO)) 잡습니다"
        case "start": en = "the racers line up and go"; ko = "출발선에서 경주가 시작됩니다"
        case "race": en = "a neck-and-neck race"; ko = "막상막하의 경주"
        case "finish": en = "the winner crosses the line"; ko = "우승자가 결승선을 통과합니다"
        case "faceoff":
            en = "the \(leadEN) faces the \(targetEN)"
            ko = "\(leadKO)\(KoreanParticles.subject(leadKO)) \(targetKO)\(KoreanParticles.and(targetKO)) 맞섭니다"
        case "clash": en = "the battle"; ko = "격렬한 대결"
        case "victory": en = "the \(leadEN) wins"; ko = "\(leadKO)\(KoreanParticles.subject(leadKO)) 승리합니다"
        case "ignition": en = "ignition and lift-off"; ko = "점화, 그리고 발사"
        case "ascent": en = "the \(leadEN) climbs into the sky"; ko = "\(leadKO)\(KoreanParticles.subject(leadKO)) 하늘로 솟아오릅니다"
        case "space": en = "the \(leadEN) reaches space"; ko = "\(leadKO)\(KoreanParticles.subject(leadKO)) 우주에 도착합니다"
        case "buildup": en = "the night sky waits"; ko = "밤하늘이 기다립니다"
        case "bursts": en = "fireworks fill the sky"; ko = "불꽃이 하늘을 수놓습니다"
        case "establish", "vista": en = "\(placeEN) at \(timeWords(time, korean: false))"; ko = "\(timeWords(time, korean: true)) \(placeKO)"
        default:
            let verbEN: String = actionWords(action, korean: false)
            let verbKO: String = actionWords(action, korean: true)
            en = leadEN.isEmpty ? placeEN : "the \(leadEN) \(verbEN)"
            ko = leadKO.isEmpty ? placeKO : "\(leadKO)\(KoreanParticles.subject(leadKO)) \(verbKO)"
        }
        return ("\(shotEN) of \(placeEN): \(en)", "\(placeKO) \(shotKO) — \(ko)")
    }

    public static func cameraWords(_ move: String, korean: Bool) -> String {
        let en: [String: String] = ["wide": "wide shot", "still": "still shot", "side": "side tracking shot", "follow": "tracking shot",
                                    "close": "close-up", "dollyIn": "slow push-in", "dollyOut": "pull-back reveal", "orbit": "orbiting shot",
                                    "low": "low-angle shot", "crane": "rising crane shot", "flyover": "aerial shot", "pan": "panning shot",
                                    "shake": "hand-held shot"]
        let ko: [String: String] = ["wide": "와이드 샷", "still": "고정 샷", "side": "측면 트래킹 샷", "follow": "트래킹 샷", "close": "클로즈업",
                                    "dollyIn": "천천히 다가가는 샷", "dollyOut": "멀어지며 드러나는 샷", "orbit": "회전 샷", "low": "로우 앵글 샷",
                                    "crane": "솟아오르는 크레인 샷", "flyover": "항공 샷", "pan": "패닝 샷", "shake": "핸드헬드 샷"]
        return korean ? (ko[move] ?? "샷") : (en[move] ?? "shot")
    }

    public static func actionWords(_ action: String, korean: Bool) -> String {
        let en: [String: String] = ["walk": "walks along", "run": "runs", "explore": "explores", "fly": "flies", "swim": "swims", "drive": "drives",
                                    "sail": "sails", "jump": "hops about", "dance": "dances", "spin": "spins", "float": "floats", "sleep": "sleeps",
                                    "eat": "eats", "play": "plays", "wave": "waves hello", "grow": "grows", "fall": "falls", "land": "lands",
                                    "orbit": "orbits", "idle": "stands", "explode": "watches the fireworks"]
        let ko: [String: String] = ["walk": "걸어갑니다", "run": "달립니다", "explore": "탐험합니다", "fly": "날아갑니다", "swim": "헤엄칩니다",
                                    "drive": "달립니다", "sail": "항해합니다", "jump": "깡충깡충 뜁니다", "dance": "춤을 춥니다", "spin": "빙글빙글 돕니다",
                                    "float": "둥실 떠다닙니다", "sleep": "잠을 잡니다", "eat": "냠냠 먹습니다", "play": "신나게 놉니다", "wave": "손을 흔듭니다",
                                    "grow": "자라납니다", "fall": "떨어집니다", "land": "착륙합니다", "orbit": "궤도를 돕니다", "idle": "서 있습니다",
                                    "explode": "불꽃놀이를 봅니다"]
        return korean ? (ko[action] ?? "움직입니다") : (en[action] ?? "moves")
    }

    public static func timeWords(_ time: String, korean: Bool) -> String {
        switch time {
        case "morning": return korean ? "아침의" : "dawn"
        case "sunset": return korean ? "노을 진" : "sunset"
        case "night": return korean ? "밤의" : "night"
        default: return korean ? "한낮의" : "midday"
        }
    }

    public static func generatedTitle(_ b: VideoBrief, cast: [Member], action: String, setting: String) -> String {
        let ko: Bool = b.korean
        let lead: String = cast.first { !$0.target }?.kind ?? cast.first?.kind ?? ""
        let target: String = cast.first { $0.target }?.kind ?? ""
        if lead.isEmpty {
            let place: String = name(setting, korean: ko)
            return ko ? "\(timeWords(resolvedTime(b), korean: true)) \(place)" : place.prefix(1).uppercased() + place.dropFirst()
        }
        let l: String = name(lead, korean: ko)
        if !target.isEmpty {
            let t: String = name(target, korean: ko)
            return ko ? "\(l)\(KoreanParticles.and(l)) \(t)" : "The \(l.capitalized) and the \(t.capitalized)"
        }
        if b.story || b.narration {
            return ko ? "\(l)의 모험" : "The \(l.capitalized)'s Adventure"
        }
        return ko ? "\(actionWords(action, korean: true).replacingOccurrences(of: "니다", with: "는")) \(l)" : "\(l.capitalized) \(actionWords(action, korean: false))"
    }

    /// One spoken line per shot (from the script, the user's words, or templates).
    public static func narrationLines(_ b: VideoBrief, shots: [VideoShot], cast: [Member], action: String, setting: String, time: String,
                               script: VideoScript?, rng: inout VideoRandom) -> [TimedText] {
        var texts: [String] = []
        if let s = script, !s.lines.isEmpty {
            texts = s.lines
        } else if let own = b.narrationText, !own.isEmpty {
            texts = sentences(own)
        } else {
            texts = shots.map { templateLine(beat: $0.beat, brief: b, cast: cast, action: action, setting: setting, time: time, rng: &rng) }
        }
        // Fit the lines to the shots: one per shot, extra lines merged into the last.
        var perShot: [String] = Array(repeating: "", count: shots.count)
        for (i, t) in texts.enumerated() {
            let slot: Int = Swift.min(i, shots.count - 1)
            perShot[slot] = perShot[slot].isEmpty ? t : perShot[slot] + " " + t
        }
        var out: [TimedText] = []
        for (i, s) in shots.enumerated() where !perShot[i].isEmpty {
            let start: Double = s.start + Swift.min(0.35, s.duration * 0.1)
            let spoken: Double = speakingTime(perShot[i], korean: b.korean)
            let end: Double = Swift.min(s.start + s.duration - 0.1, start + Swift.max(spoken, 1.2))
            out.append(TimedText(start: start, end: Swift.max(end, start + 0.8), text: perShot[i]))
        }
        return out
    }

    /// Rough speaking time (English ~15 characters a second, Korean ~7 syllables).
    public static func speakingTime(_ text: String, korean: Bool) -> Double {
        let n: Double = Double(text.filter { !$0.isWhitespace }.count)
        return korean ? n / 6.5 + 0.3 : n / 14 + 0.3
    }

    public static func sentences(_ text: String) -> [String] {
        var out: [String] = []
        var current = ""
        for ch in text {
            current.append(ch)
            if ".!?。".contains(ch) {
                let s: String = current.trimmingCharacters(in: .whitespaces)
                if !s.isEmpty { out.append(s) }
                current = ""
            }
        }
        let rest: String = current.trimmingCharacters(in: .whitespaces)
        if !rest.isEmpty { out.append(rest) }
        return out
    }

    public static func templateLine(beat: String, brief b: VideoBrief, cast: [Member], action: String, setting: String, time: String,
                             rng: inout VideoRandom) -> String {
        let ko: Bool = b.korean
        let lead: String = cast.first { !$0.target }?.kind ?? cast.first?.kind ?? ""
        let target: String = cast.first { $0.target }?.kind ?? ""
        let l: String = lead.isEmpty ? (ko ? "누군가" : "someone") : name(lead, korean: ko)
        let t: String = target.isEmpty ? (ko ? "무언가" : "something") : name(target, korean: ko)
        let place: String = name(setting, korean: ko)
        let when: String = timeWords(time, korean: ko)
        let iga: String = KoreanParticles.subject(l)
        let eulReul: String = KoreanParticles.object(t)
        let options: [String]
        switch beat {
        case "notice":
            options = ko ? ["\(when) \(place), 호기심 많은 \(l)\(iga) \(t)\(eulReul) 발견했습니다.", "어느 날 \(place)에서 \(l)\(iga) \(t)\(eulReul) 보았습니다."]
                : ["One bright day in \(place), a curious \(l) spotted a \(t).", "In \(place), a little \(l) noticed something: a \(t)!"]
        case "chase":
            options = ko ? ["그리고 추격이 시작됐습니다! \(l)\(iga) 힘껏 달립니다.", "\(t)\(KoreanParticles.subject(t)) 달아나고, \(l)\(iga) 그 뒤를 쫓습니다."]
                : ["And the chase was on! The \(l) dashed after the \(t).", "Away went the \(t), and after it, as fast as it could, the \(l)."]
        case "catch":
            options = ko ? ["마침내 \(l)\(iga) \(t)\(eulReul) 잡았습니다. 정말 신나는 하루였어요!", "드디어 잡았다! \(l)\(iga) 기뻐서 폴짝 뜁니다."]
                : ["At last, the \(l) caught the \(t). What a day!", "Got it! The \(l) leapt for joy."]
        case "start": options = ko ? ["\(place)의 출발선, 모두가 숨을 죽입니다.", "준비, 출발!"] : ["At the starting line, everyone held their breath.", "Ready... set... go!"]
        case "race": options = ko ? ["막상막하! 누가 이길까요?", "엎치락뒤치락, 승부는 아무도 모릅니다."] : ["Neck and neck! Who will win?", "They traded the lead again and again."]
        case "finish": options = ko ? ["그리고 결승선을 가장 먼저 통과한 건... 바로 \(l)입니다!"] : ["And first across the line... the \(l)!"]
        case "faceoff":
            options = ko ? ["\(place)에서 용감한 \(l)\(iga) \(t)\(KoreanParticles.and(t)) 마주했습니다."] : ["In \(place), a brave \(l) stood face to face with a fearsome \(t)."]
        case "clash": options = ko ? ["치열한 대결이 시작됩니다!"] : ["The battle began, fierce and fast!"]
        case "victory": options = ko ? ["마지막 일격! \(l)\(iga) 승리했습니다."] : ["With one final strike, the \(l) won the day."]
        case "ignition": options = ko ? ["삼, 이, 일... 점화! 발사!"] : ["Three, two, one... ignition! Lift-off!"]
        case "ascent": options = ko ? ["\(l)\(iga) 굉음을 내며 하늘 높이 솟아오릅니다."] : ["The \(l) roared into the sky, higher and higher."]
        case "space": options = ko ? ["그리고 고요... 이곳은 우주입니다."] : ["And then, silence. Welcome to space."]
        case "buildup": options = ko ? ["\(when) \(place), 모두가 하늘을 올려다봅니다."] : ["On a clear night, everyone looked up at the sky."]
        case "bursts": options = ko ? ["하늘이 수천 가지 빛깔로 물듭니다!"] : ["The sky burst into a thousand colours!"]
        case "establish": options = ko ? ["여기는 \(when) \(place)입니다."] : ["This is \(place), at \(when)."]
        case "vista": options = ko ? ["빛으로 그린 듯한, 고요한 순간."] : ["A quiet moment, painted in light."]
        case "enter":
            options = ko ? ["\(when) \(place), \(l)\(iga) 길을 나섭니다.", "\(l)\(iga) \(place)\(KoreanParticles.direction(place)) 향합니다."]
                : ["On a fine \(when == "night" ? "night" : "day"), our \(l) set off into \(place).", "Here comes the \(l), off to see \(place)."]
        case "journey":
            options = ko ? ["한 걸음, 또 한 걸음. 볼 것이 정말 많습니다.", "\(l)\(iga) 신기한 듯 주위를 둘러봅니다."]
                : ["Step by step, there was so much to see.", "Every corner held something new."]
        case "arrive": options = ko ? ["그리고 마침내, 멋진 곳에 도착했습니다."] : ["And at last, something wonderful was waiting."]
        case "glide": options = ko ? ["\(place), \(l)\(iga) 유유히 움직입니다."] : ["In \(place), a \(l) glided along, calm and free."]
        case "follow": options = ko ? ["어디로 가는 걸까요?"] : ["Where will it go next?"]
        case "groove": options = ko ? ["음악이 흐르자 \(l)\(iga) 춤을 추기 시작합니다."] : ["The music started, and the \(l) just had to dance."]
        case "closeup": options = ko ? ["멋진 동작!"] : ["Look at those moves!"]
        case "finale": options = ko ? ["마지막은 화려하게!"] : ["And a big finish!"]
        case "orbit": options = ko ? ["\(l)\(iga) 천천히 궤도를 돕니다."] : ["Slowly, the \(l) circled around."]
        case "moment":
            switch action {
            case "grow": options = ko ? ["작은 씨앗에서 \(l)\(iga) 피어납니다."] : ["From a tiny seed, a \(l) began to grow."]
            case "sleep": options = ko ? ["쉿, \(l)\(iga) 곤히 자고 있어요."] : ["Shh... the \(l) is fast asleep."]
            default: options = ko ? ["\(place)의 \(l)."] : ["The \(l), in \(place)."]
            }
        default:
            options = ko ? ["\(l)\(iga) \(actionWords(action, korean: true))"] : ["The \(l) \(actionWords(action, korean: false))."]
        }
        return rng.pick(options)
    }

    // MARK: Music and sound

    public static func musicSpec(_ b: VideoBrief, mood: String, rng: inout VideoRandom) -> MusicSpec {
        var genre: String = b.genre ?? ""
        if genre.isEmpty {
            switch b.style {
            case .pixel2D: genre = "chiptune"
            case .hd2D: genre = "orchestral"
            case .flat2D: genre = "playful"
            case .toon3D: genre = mood == "calm" ? "piano" : "pop"
            case .realistic: genre = "cinematic"
            }
            if mood == "scary" || mood == "mysterious" { genre = b.style == .pixel2D ? "chiptune" : "cinematic" }
        }
        let tempos: [String: Double] = ["happy": 112, "calm": 76, "epic": 96, "mysterious": 84, "scary": 70, "sad": 68, "romantic": 72,
                                        "energetic": 128, "funny": 118]
        let minor: Bool = ["sad", "scary", "mysterious", "epic"].contains(mood)
        let majorProgressions: [[Int]] = [[0, 4, 5, 3], [0, 5, 3, 4], [0, 3, 4, 3], [0, 3, 0, 4]]
        let minorProgressions: [[Int]] = [[0, 5, 2, 6], [0, 3, 4, 0], [0, 6, 5, 4], [0, 5, 3, 4]]
        let progression: [Int] = minor ? rng.pick(minorProgressions) : rng.pick(majorProgressions)
        var tempo: Double = tempos[mood] ?? 100
        if b.speed > 1.4 { tempo *= 1.1 }
        if b.speed < 0.7 { tempo *= 0.9 }
        return MusicSpec(mood: mood, genre: genre, tempo: tempo, root: 57 + rng.int(7), minor: minor, progression: progression, seed: b.seed &+ 77)
    }

    /// Footsteps on every step, whooshes, bangs and the sound of the place.
    public static func soundCues(shots: [VideoShot], setting: String, weather: String, time: String, rng: inout VideoRandom) -> [SoundCue] {
        var out: [SoundCue] = []
        var voiced: Set<String> = []
        for shot in shots {
            let ambience: String = ambientSound(setting: shot.setting, weather: weather, time: time)
            if !ambience.isEmpty { out.append(SoundCue(time: shot.start, kind: ambience, duration: shot.duration, gain: 0.35, pan: 0)) }
            if shot.transitionIn == .flash { out.append(SoundCue(time: shot.start, kind: "whoosh", duration: 0.6, gain: 0.5, pan: 0)) }
            let focusX: Double = shot.focus.map { VideoMotion.position($0, at: shot.duration / 2).x } ?? 0
            // Each character speaks up once: a meow, a bark, a growl.
            for track in shot.actors where track.id < 90 && voiced.count < 3 {
                guard let voice = creatureVoice[track.kind], !voiced.contains(track.kind) else { continue }
                let at: Double = Swift.min(shot.duration * 0.3, 1.5)
                guard VideoMotion.pose(track, at: at).visible else { continue }
                let pan: Double = ((VideoMotion.position(track, at: at).x - focusX) / 4).clamped(-0.8, 0.8)
                let length: Double = voice == "growl" ? 1.2 : (voice == "meow" ? 0.6 : (voice == "beep" ? 0.4 : 0.3))
                out.append(SoundCue(time: shot.start + at, kind: voice, duration: length, gain: 0.45, pan: pan))
                voiced.insert(track.kind)
            }
            for track in shot.actors where track.id < 90 {
                let living: Bool = !VideoVocabulary.vehicles.contains(track.kind) && !VideoVocabulary.props.contains(track.kind) && track.kind != "slime"
                let fps: Double = 30
                var lastPhase: Double = -1
                var t: Double = 0
                var engineAdded = false
                while t < shot.duration {
                    let pose: ActorPose = VideoMotion.pose(track, at: t)
                    let action: String = track.action(at: t)
                    let pan: Double = ((pose.position.x - focusX) / 4).clamped(-0.8, 0.8)
                    if pose.visible {
                        if living && ["walk", "run", "chase", "race", "explore", "play"].contains(action) && pose.speed > 0.15 {
                            // A step at each half cycle.
                            let half: Double = (pose.phase * 2).rounded(.down)
                            let previousHalf: Double = (lastPhase * 2).rounded(.down)
                            if lastPhase >= 0 && half != previousHalf && out.filter({ $0.kind == "step" }).count < 400 {
                                out.append(SoundCue(time: shot.start + t, kind: "step", duration: 0.12, gain: action == "walk" ? 0.25 : 0.35, pan: pan))
                            }
                        }
                        if action == "jump" && lastPhase > 0.8 && pose.phase < 0.2 {
                            out.append(SoundCue(time: shot.start + t, kind: track.kind == "slime" ? "squish" : "boing", duration: 0.35, gain: 0.4, pan: pan))
                        }
                        if !engineAdded && (action == "drive" || (action == "fly" && ["airplane", "helicopter", "spaceship"].contains(track.kind))) {
                            let kind: String = track.kind == "helicopter" ? "rotor" : (action == "drive" ? "engine" : "jet")
                            out.append(SoundCue(time: shot.start, kind: kind, duration: shot.duration, gain: 0.35, pan: 0))
                            engineAdded = true
                        }
                    }
                    lastPhase = pose.phase
                    t += 1 / fps
                }
            }
            for e in shot.effects {
                let at: Double = shot.start + e.start
                switch e.kind {
                case "firework":
                    out.append(SoundCue(time: Swift.max(at - 0.6, shot.start), kind: "whistle", duration: 0.6, gain: 0.25, pan: (e.position.x / 6).clamped(-0.8, 0.8)))
                    out.append(SoundCue(time: at, kind: "bang", duration: 1.4, gain: 0.55 * e.intensity, pan: (e.position.x / 6).clamped(-0.8, 0.8)))
                case "sparkle": out.append(SoundCue(time: at, kind: "chime", duration: 1.2, gain: 0.4, pan: 0))
                case "hearts": out.append(SoundCue(time: at, kind: "pop", duration: 0.3, gain: 0.3, pan: 0))
                case "exclaim": out.append(SoundCue(time: at, kind: "blip", duration: 0.25, gain: 0.4, pan: 0))
                case "question": out.append(SoundCue(time: at, kind: "blip", duration: 0.25, gain: 0.3, pan: 0))
                case "spark": out.append(SoundCue(time: at, kind: "clash", duration: 0.4, gain: 0.45, pan: (e.position.x / 4).clamped(-0.8, 0.8)))
                case "flash": out.append(SoundCue(time: at, kind: "thud", duration: 0.5, gain: 0.55, pan: 0))
                case "confetti": out.append(SoundCue(time: at, kind: "cheer", duration: 1.6, gain: 0.35, pan: 0))
                case "lightning": out.append(SoundCue(time: at + 0.3, kind: "thunder", duration: 2.5, gain: 0.6, pan: (e.position.x / 6).clamped(-0.8, 0.8)))
                case "smoke": out.append(SoundCue(time: at, kind: "rumble", duration: e.duration, gain: 0.5, pan: 0))
                case "fire":
                    if shot.beat == "ascent" || shot.beat == "ignition" {
                        out.append(SoundCue(time: at, kind: "roar", duration: Swift.min(e.duration, shot.duration - e.start), gain: 0.55, pan: 0))
                    }
                case "shootingStar": out.append(SoundCue(time: at, kind: "twinkle", duration: 0.8, gain: 0.2, pan: (e.position.x / 8).clamped(-0.8, 0.8)))
                default: break
                }
            }
        }
        _ = rng.unit()
        return out.sorted { $0.time < $1.time }
    }

    public static let creatureVoice: [String: String] = ["cat": "meow", "dog": "bark", "bird": "tweet", "dragon": "growl", "dinosaur": "growl",
                                                  "monster": "growl", "robot": "beep"]

    public static func ambientSound(setting: String, weather: String, time: String) -> String {
        if weather == "rain" || weather == "storm" { return "rain" }
        switch setting {
        case "beach", "ocean": return "waves"
        case "lake": return "water"
        case "city", "road": return "city"
        case "underwater": return "underwater"
        case "space", "moon", "mars": return "spacehum"
        case "snow", "desert", "mountains", "sky": return "wind"
        case "dungeon": return "drips"
        case "volcano": return "rumble"
        case "room": return ""
        default: return time == "night" ? "crickets" : "birds"
        }
    }
}

/// Korean particles that depend on whether the word ends in a consonant.
public enum KoreanParticles {
    public static func hasBatchim(_ word: String) -> Bool {
        guard let last = word.last else { return false }
        return Hangul.hasFinalConsonant(last) ?? false
    }

    public static func subject(_ word: String) -> String { hasBatchim(word) ? "이" : "가" }
    public static func object(_ word: String) -> String { hasBatchim(word) ? "을" : "를" }
    public static func topic(_ word: String) -> String { hasBatchim(word) ? "은" : "는" }
    public static func and(_ word: String) -> String { hasBatchim(word) ? "과" : "와" }

    /// (으)로: "로" after a vowel or ㄹ, "으로" after other consonants.
    public static func direction(_ word: String) -> String {
        guard let last = word.last, let final = Hangul.finalConsonant(last) else { return "로" }
        return final == "ㄹ" ? "로" : "으로"
    }
}
