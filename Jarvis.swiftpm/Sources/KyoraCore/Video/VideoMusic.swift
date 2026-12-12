import Foundation

/// One note of the score.
public struct ScoreNote: Equatable {
    public var time: Double
    public var duration: Double
    /// MIDI pitch (drums: ignored except toms, woodblock, timpani).
    public var pitch: Double
    public var velocity: Double
    public var instrument: Instrument
    public var pan: Double
    /// Reverb send (0…1).
    public var send: Double

    public init(time: Double, duration: Double, pitch: Double, velocity: Double, instrument: Instrument, pan: Double, send: Double) {
        self.time = time
        self.duration = duration
        self.pitch = pitch
        self.velocity = velocity
        self.instrument = instrument
        self.pan = pan
        self.send = send
    }
}

/// A piece of music written for one video.
public struct Score: Equatable {
    public var notes: [ScoreNote]
    public var tempo: Double
    public var bars: Int
    public var beatsPerBar: Int
    /// Seconds from the start to the downbeat of the last (final chord) bar.
    public var finalBarTime: Double
    public var genre: String
    public var mood: String

    public var beat: Double { 60 / tempo }
    public var barLength: Double { beat * Double(beatsPerBar) }

    public init(notes: [ScoreNote], tempo: Double, bars: Int, beatsPerBar: Int, finalBarTime: Double, genre: String, mood: String) {
        self.notes = notes
        self.tempo = tempo
        self.bars = bars
        self.beatsPerBar = beatsPerBar
        self.finalBarTime = finalBarTime
        self.genre = genre
        self.mood = mood
    }
}

/// Writes original music for a `MusicSpec`: harmony from the chord progression, melodies
/// built from motifs that repeat and answer each other, bass lines, accompaniment and
/// drum grooves in the style of the genre, sized to end exactly with the video.
public enum VideoComposer {
    public enum LeadStyle { case legato, staccato, sparse, none }
    public enum ChordStyle { case pad, stabs, broken, strum, comp, alberti, power, pizz, none }
    public enum BassStyle { case root, rootFifth, octave8, walking, chipArp, drone, pump, none }
    public enum CounterStyle { case arp16, arp8, bells, ostinato, none }
    public enum DrumStyle { case none, chip, pop, rock, jazz, lofi, electronic, march, epic, playful, acoustic, heartbeat, soft }

    public struct Band {
        public var lead: Instrument?
        public var leadOctave: Int
        public var leadStyle: LeadStyle
        public var counter: Instrument?
        public var counterStyle: CounterStyle
        public var chords: Instrument?
        public var chordStyle: ChordStyle
        public var pad: Instrument?
        public var bass: Instrument?
        public var bassStyle: BassStyle
        public var drums: DrumStyle
        public var swing: Double
        public var reverb: Double
        public var sevenths: Bool

        public init(lead: Instrument? = nil, leadOctave: Int, leadStyle: LeadStyle, counter: Instrument? = nil, counterStyle: CounterStyle, chords: Instrument? = nil, chordStyle: ChordStyle, pad: Instrument? = nil, bass: Instrument? = nil, bassStyle: BassStyle, drums: DrumStyle, swing: Double, reverb: Double, sevenths: Bool) {
            self.lead = lead
            self.leadOctave = leadOctave
            self.leadStyle = leadStyle
            self.counter = counter
            self.counterStyle = counterStyle
            self.chords = chords
            self.chordStyle = chordStyle
            self.pad = pad
            self.bass = bass
            self.bassStyle = bassStyle
            self.drums = drums
            self.swing = swing
            self.reverb = reverb
            self.sevenths = sevenths
        }
    }

    /// The band for a genre, adjusted for the mood.
    public static func band(genre: String, mood: String) -> Band {
        var b: Band
        switch genre {
        case "chiptune":
            b = Band(lead: .pulseLead, leadOctave: 12, leadStyle: .legato, counter: .pulseHarmony, counterStyle: .arp16, chords: nil, chordStyle: .none,
                     pad: nil, bass: .triangleBass, bassStyle: .chipArp, drums: .chip, swing: 0, reverb: 0.06, sevenths: false)
        case "orchestral":
            b = Band(lead: .flute, leadOctave: 12, leadStyle: .legato, counter: .harp, counterStyle: .arp8, chords: nil, chordStyle: .none,
                     pad: .strings, bass: .pizzicato, bassStyle: .rootFifth, drums: .soft, swing: 0, reverb: 0.4, sevenths: false)
        case "playful":
            b = Band(lead: .marimba, leadOctave: 12, leadStyle: .staccato, counter: .glockenspiel, counterStyle: .bells, chords: .pizzicato, chordStyle: .pizz,
                     pad: nil, bass: .bassoon, bassStyle: .rootFifth, drums: .playful, swing: 0.08, reverb: 0.16, sevenths: false)
        case "pop":
            b = Band(lead: .pluckSynth, leadOctave: 12, leadStyle: .legato, counter: .glockenspiel, counterStyle: .bells, chords: .epiano, chordStyle: .comp,
                     pad: .pad, bass: .synthBass, bassStyle: .rootFifth, drums: .pop, swing: 0, reverb: 0.2, sevenths: false)
        case "piano":
            b = Band(lead: .piano, leadOctave: 12, leadStyle: .legato, counter: nil, counterStyle: .none, chords: .piano, chordStyle: .broken,
                     pad: nil, bass: nil, bassStyle: .none, drums: .none, swing: 0, reverb: 0.32, sevenths: false)
        case "cinematic":
            b = Band(lead: .horn, leadOctave: 0, leadStyle: .sparse, counter: .strings, counterStyle: .ostinato, chords: nil, chordStyle: .none,
                     pad: .strings, bass: .strings, bassStyle: .drone, drums: .epic, swing: 0, reverb: 0.5, sevenths: false)
        case "electronic":
            b = Band(lead: .pluckSynth, leadOctave: 12, leadStyle: .legato, counter: .pluckSynth, counterStyle: .arp16, chords: nil, chordStyle: .none,
                     pad: .supersaw, bass: .synthBass, bassStyle: .octave8, drums: .electronic, swing: 0, reverb: 0.22, sevenths: false)
        case "lofi":
            b = Band(lead: .epiano, leadOctave: 12, leadStyle: .sparse, counter: nil, counterStyle: .none, chords: .epiano, chordStyle: .comp,
                     pad: nil, bass: .uprightBass, bassStyle: .root, drums: .lofi, swing: 0.14, reverb: 0.22, sevenths: true)
        case "rock":
            b = Band(lead: .distGuitar, leadOctave: 12, leadStyle: .legato, counter: nil, counterStyle: .none, chords: .distGuitar, chordStyle: .power,
                     pad: nil, bass: .synthBass, bassStyle: .pump, drums: .rock, swing: 0, reverb: 0.12, sevenths: false)
        case "jazz":
            b = Band(lead: .piano, leadOctave: 12, leadStyle: .legato, counter: nil, counterStyle: .none, chords: .epiano, chordStyle: .comp,
                     pad: nil, bass: .uprightBass, bassStyle: .walking, drums: .jazz, swing: 0.16, reverb: 0.2, sevenths: true)
        case "acoustic":
            b = Band(lead: .flute, leadOctave: 12, leadStyle: .legato, counter: nil, counterStyle: .none, chords: .guitar, chordStyle: .strum,
                     pad: nil, bass: .uprightBass, bassStyle: .rootFifth, drums: .acoustic, swing: 0, reverb: 0.2, sevenths: false)
        default:
            b = Band(lead: .marimba, leadOctave: 12, leadStyle: .staccato, counter: nil, counterStyle: .none, chords: .pizzicato, chordStyle: .pizz,
                     pad: nil, bass: .bassoon, bassStyle: .rootFifth, drums: .playful, swing: 0.05, reverb: 0.16, sevenths: false)
        }
        switch mood {
        case "calm", "sad", "romantic":
            if b.drums != .chip { b.drums = .none }
            if b.leadStyle == .staccato { b.leadStyle = .legato }
            if genre == "orchestral" || genre == "cinematic" {
                b.lead = mood == "sad" ? .piano : .flute
                b.leadOctave = 12
                b.leadStyle = .legato
                b.counter = .harp
                b.counterStyle = .arp8
                b.bassStyle = .root
            }
            if genre == "pop" || genre == "playful" {
                b.chords = .piano
                b.chordStyle = .broken
                b.pad = .strings
            }
            if mood == "romantic" && b.pad == nil { b.pad = .strings }
        case "scary":
            b = Band(lead: .celesta, leadOctave: 12, leadStyle: .sparse, counter: nil, counterStyle: .none, chords: nil, chordStyle: .none,
                     pad: genre == "chiptune" ? .pulseHarmony : .strings, bass: genre == "chiptune" ? .triangleBass : .strings, bassStyle: .drone,
                     drums: .heartbeat, swing: 0, reverb: 0.6, sevenths: false)
        case "mysterious":
            b.lead = genre == "chiptune" ? .pulseLead : .celesta
            b.leadStyle = .sparse
            b.counter = genre == "chiptune" ? .pulseHarmony : .harp
            b.counterStyle = .arp8
            if genre != "chiptune" { b.pad = .pad }
            b.bassStyle = .drone
            if b.drums != .chip { b.drums = .none }
            b.reverb = Swift.max(b.reverb, 0.45)
        case "epic":
            if genre == "orchestral" || genre == "cinematic" {
                b.lead = .brass
                b.leadOctave = 0
                b.leadStyle = .legato
                b.counter = .strings
                b.counterStyle = .ostinato
                b.pad = .choir
                b.bass = .strings
                b.bassStyle = .rootFifth
                b.drums = .epic
            }
        case "energetic":
            if b.drums == .none || b.drums == .soft { b.drums = genre == "orchestral" ? .march : .pop }
        case "funny":
            b.lead = genre == "chiptune" ? .pulseLead : .xylophone
            b.leadStyle = .staccato
            if genre != "chiptune" {
                b.bass = .bassoon
                b.bassStyle = .rootFifth
                b.drums = .playful
            }
            b.swing = Swift.max(b.swing, 0.1)
        default:
            break
        }
        return b
    }

    // MARK: Harmony

    public static func scale(minor: Bool) -> [Int] { minor ? [0, 2, 3, 5, 7, 8, 10] : [0, 2, 4, 5, 7, 9, 11] }

    /// Pitch classes (semitones above the key root) of the chord on a scale degree.
    public static func chord(degree: Int, minor: Bool, seventh: Bool, dominantMajor: Bool = false) -> [Int] {
        let s: [Int] = scale(minor: minor)
        var out: [Int] = []
        let count: Int = seventh ? 4 : 3
        for k in 0..<count {
            let idx: Int = degree + k * 2
            var pc: Int = s[((idx % 7) + 7) % 7] + 12 * (idx / 7)
            // Harmonic minor: the V chord gets a major third (the leading tone).
            if minor && dominantMajor && ((degree % 7) + 7) % 7 == 4 && k == 1 { pc += 1 }
            out.append(pc)
        }
        return out
    }

    /// The chord tones placed near `center`, moving as little as possible from `previous`.
    public static func voicing(_ pcs: [Int], root: Int, center: Int, previous: [Int]) -> [Int] {
        var best: [Int] = []
        var bestCost: Double = 1e9
        for inversion in 0..<pcs.count {
            for octave in -1...1 {
                var notes: [Int] = []
                for k in 0..<pcs.count {
                    let idx: Int = (k + inversion) % pcs.count
                    var n: Int = root + pcs[idx] + 12 * octave
                    while let last = notes.last, n <= last { n += 12 }
                    notes.append(n)
                }
                let mid: Double = Double(notes[0] + notes[notes.count - 1]) / 2
                var cost: Double = Swift.abs(mid - Double(center)) * 0.6
                if !previous.isEmpty {
                    for (a, b) in zip(notes, previous) { cost += Double(Swift.abs(a - b)) }
                }
                if cost < bestCost {
                    bestCost = cost
                    best = notes
                }
            }
        }
        return best
    }

    // MARK: Composition

    public static func compose(_ spec: MusicSpec, duration: Double) -> Score {
        let band: Band = band(genre: spec.genre, mood: spec.mood)
        var rng = VideoRandom(spec.seed)
        let beatsPerBar: Int = 4
        // Fit a whole number of bars, then a final chord that rings out to the end.
        let tail: Double = Swift.min(2.2, Swift.max(0.8, duration * 0.12))
        let musical: Double = Swift.max(duration - tail, 1)
        var tempo: Double = spec.tempo.clamped(50, 180)
        var barLength: Double = 60 / tempo * Double(beatsPerBar)
        var bars: Int = Swift.max(1, Int((musical / barLength).rounded()))
        let fitted: Double = 60 * Double(beatsPerBar) * Double(bars) / musical
        if Swift.abs(fitted - tempo) / tempo < 0.14 {
            tempo = fitted
        } else {
            bars = Swift.max(1, Int(musical / barLength))
        }
        barLength = 60 / tempo * Double(beatsPerBar)
        let beat: Double = 60 / tempo
        let sixteenth: Double = beat / 4
        let root: Int = spec.root
        let minor: Bool = spec.minor

        // Bar plan: intro, phrases of four bars, the final chord.
        let introBars: Int = bars >= 14 ? 2 : (bars >= 6 ? 1 : 0)
        let progressionA: [Int] = spec.progression.isEmpty ? [0, 4, 5, 3] : spec.progression
        let progressionB: [Int] = minor ? [5, 6, 0, 4] : [3, 4, 0, 5]
        var degrees: [Int] = []
        var sections: [Character] = []
        for i in 0..<(bars + 1) {
            if i < introBars {
                degrees.append(progressionA[i % progressionA.count])
                sections.append("I")
                continue
            }
            let k: Int = i - introBars
            let phrase: Int = k / 4
            let letter: Character = (phrase % 4 == 2) ? "B" : "A"
            let prog: [Int] = letter == "B" ? progressionB : progressionA
            degrees.append(prog[k % 4 % prog.count])
            sections.append(letter)
        }
        // Cadence: dominant before the end, tonic on the final bar.
        if bars >= 2 { degrees[bars - 1] = 4 }
        degrees[bars] = 0
        sections[bars] = "F"

        var notes: [ScoreNote] = []
        let finalTime: Double = Double(bars) * barLength
        func time(_ bar: Int, _ step: Int) -> Double {
            var t: Double = Double(bar) * barLength + Double(step) * sixteenth
            // Swing pushes the off-beat eighths late.
            if band.swing > 0 && step % 4 == 2 { t += band.swing * beat }
            return t
        }

        // Chord tones per bar.
        var chordPCs: [[Int]] = []
        for i in 0...bars {
            let dominant: Bool = i == bars - 1 || (degrees[i] == 4 && i + 1 <= bars && degrees[i + 1] == 0)
            chordPCs.append(chord(degree: degrees[i], minor: minor, seventh: band.sevenths && i < bars, dominantMajor: dominant))
        }

        // Pad and chords.
        var previous: [Int] = []
        for i in 0...bars {
            let isFinal: Bool = i == bars
            let v: [Int] = voicing(chordPCs[i], root: root, center: root + 4, previous: previous)
            previous = v
            let start: Double = Double(i) * barLength
            let length: Double = isFinal ? tail + 0.2 : barLength
            if let pad = band.pad {
                let padVoices: [Int] = band.drums == .heartbeat ? [v[0] - 12, v[0] - 11] : v
                for (k, n) in padVoices.enumerated() {
                    notes.append(ScoreNote(time: start, duration: length * 0.98, pitch: Double(n), velocity: isFinal ? 0.7 : 0.55,
                                           instrument: pad, pan: Double(k - 1) * 0.35, send: band.reverb + 0.2))
                }
            }
            if let inst = band.chords {
                notes.append(contentsOf: chordPattern(band.chordStyle, inst: inst, voicing: v, bar: i, isFinal: isFinal, final: length,
                                                     time: time, sixteenth: sixteenth, reverb: band.reverb, rng: &rng))
            }
        }

        // Bass.
        if let bass = band.bass {
            for i in 0...bars {
                let pcs: [Int] = chordPCs[i]
                let bassRoot: Int = root - 24 + pcs[0] + (root - 24 + pcs[0] < 33 ? 12 : 0)
                let nextRoot: Int = i < bars ? root - 24 + chordPCs[i + 1][0] : bassRoot
                notes.append(contentsOf: bassPattern(band.bassStyle, inst: bass, root: bassRoot, fifth: bassRoot + pcs[2] - pcs[0],
                                                    third: bassRoot + pcs[1] - pcs[0], next: nextRoot, bar: i, isFinal: i == bars,
                                                    tail: tail, time: time, beat: beat, keyRoot: root - 24, rng: &rng))
            }
        }

        // Counter line.
        if let counter = band.counter {
            for i in 0..<bars where i >= introBars || band.counterStyle == .arp16 || band.counterStyle == .ostinato {
                let v: [Int] = voicing(chordPCs[i], root: root, center: root + 12, previous: [])
                notes.append(contentsOf: counterPattern(band.counterStyle, inst: counter, voicing: v, bar: i, time: time,
                                                        reverb: band.reverb, rng: &rng))
            }
        }

        // Melody.
        if let lead = band.lead, band.leadStyle != .none {
            let scaleNotes: [Int] = scaleRange(root: root, minor: minor, low: root + band.leadOctave - 5, high: root + band.leadOctave + 16)
            var motifA: [MelodyNote] = []
            var motifB: [MelodyNote] = []
            var current: Int = nearestIndex(scaleNotes, to: root + band.leadOctave + 4)
            var bar: Int = introBars
            while bar < bars {
                let phraseBars: Int = Swift.min(4, bars - bar)
                let letter: Character = sections[bar]
                let isLastPhrase: Bool = bar + phraseBars >= bars
                var phrase: [MelodyNote]
                if letter == "A" && !motifA.isEmpty && phraseBars == 4 && !isLastPhrase {
                    phrase = motifA
                } else if letter == "B" && !motifB.isEmpty && phraseBars == 4 {
                    phrase = motifB
                } else {
                    phrase = melodyPhrase(bars: phraseBars, firstBar: bar, chords: chordPCs, root: root, scaleNotes: scaleNotes,
                                          start: &current, style: band.leadStyle, endOnTonic: isLastPhrase, rng: &rng)
                    if letter == "A" && motifA.isEmpty && phraseBars == 4 { motifA = phrase }
                    if letter == "B" && motifB.isEmpty && phraseBars == 4 { motifB = phrase }
                }
                for m in phrase {
                    let t: Double = time(bar + m.bar, m.step)
                    var d: Double = Double(m.length) * sixteenth
                    if band.leadStyle == .staccato { d = Swift.min(d * 0.45, 0.22) } else { d *= 0.95 }
                    notes.append(ScoreNote(time: t, duration: d, pitch: Double(scaleNotes[m.index]), velocity: m.velocity,
                                           instrument: lead, pan: 0.05, send: band.reverb))
                }
                bar += phraseBars
            }
            // The last note: the tonic, held through the final chord.
            let tonic: Int = nearestPitch(root + band.leadOctave, pitchClass: root % 12)
            notes.append(ScoreNote(time: finalTime, duration: tail * 0.9, pitch: Double(tonic), velocity: 0.75, instrument: lead, pan: 0.05,
                                   send: band.reverb))
        }

        // Drums.
        notes.append(contentsOf: drumPart(band.drums, bars: bars, introBars: introBars, time: time, beat: beat, root: root, rng: &rng))
        notes.sort { $0.time < $1.time }
        return Score(notes: notes, tempo: tempo, bars: bars, beatsPerBar: beatsPerBar, finalBarTime: finalTime, genre: spec.genre, mood: spec.mood)
    }

    // MARK: Melody

    public struct MelodyNote: Equatable {
        public var bar: Int
        public var step: Int
        public var length: Int
        public var index: Int
        public var velocity: Double

        public init(bar: Int, step: Int, length: Int, index: Int, velocity: Double) {
            self.bar = bar
            self.step = step
            self.length = length
            self.index = index
            self.velocity = velocity
        }
    }

    public static func scaleRange(root: Int, minor: Bool, low: Int, high: Int) -> [Int] {
        let pcs: [Int] = scale(minor: minor).map { ($0 + root) % 12 }
        var out: [Int] = []
        for n in low...high where pcs.contains(((n % 12) + 12) % 12) { out.append(n) }
        return out
    }

    public static func nearestIndex(_ notes: [Int], to pitch: Int) -> Int {
        var best: Int = 0
        for (i, n) in notes.enumerated() where Swift.abs(n - pitch) < Swift.abs(notes[best] - pitch) { best = i }
        return best
    }

    public static func nearestPitch(_ around: Int, pitchClass: Int) -> Int {
        var best: Int = around
        var bestD: Int = 99
        for n in (around - 6)...(around + 6) where ((n % 12) + 12) % 12 == pitchClass {
            if Swift.abs(n - around) < bestD {
                bestD = Swift.abs(n - around)
                best = n
            }
        }
        return best
    }

    /// Rhythms for one bar, as (step, length) in sixteenths.
    public static let rhythms: [[(Int, Int)]] = [
        [(0, 4), (4, 4), (8, 4), (12, 4)],
        [(0, 2), (2, 2), (4, 4), (8, 4), (12, 4)],
        [(0, 6), (6, 2), (8, 4), (12, 4)],
        [(0, 4), (4, 2), (6, 2), (8, 8)],
        [(0, 2), (2, 2), (4, 2), (6, 2), (8, 4), (12, 4)],
        [(0, 3), (3, 3), (6, 2), (8, 4), (12, 2), (14, 2)],
        [(0, 4), (4, 4), (8, 2), (10, 2), (12, 4)],
        [(2, 2), (4, 4), (8, 2), (10, 6)],
    ]
    public static let sparseRhythms: [[(Int, Int)]] = [
        [(0, 8), (8, 8)],
        [(0, 12), (12, 4)],
        [(0, 4), (4, 12)],
        [(0, 16)],
    ]
    public static let cadences: [[(Int, Int)]] = [
        [(0, 4), (4, 4), (8, 8)],
        [(0, 6), (6, 2), (8, 8)],
        [(0, 8), (8, 8)],
        [(0, 4), (4, 12)],
    ]

    /// A phrase: bar 1 states a motif, bar 2 repeats its rhythm and shape on the new chord,
    /// bar 3 develops, bar 4 cadences on a chord tone (the tonic at the very end).
    public static func melodyPhrase(bars: Int, firstBar: Int, chords: [[Int]], root: Int, scaleNotes: [Int], start: inout Int,
                             style: LeadStyle, endOnTonic: Bool, rng: inout VideoRandom) -> [MelodyNote] {
        var out: [MelodyNote] = []
        let pool: [[(Int, Int)]] = style == .sparse ? sparseRhythms : rhythms
        let motifRhythm: [(Int, Int)] = rng.pick(pool)
        var motifShape: [Int] = []
        var current: Int = start
        let top: Int = scaleNotes.count - 1
        for b in 0..<bars {
            let isCadence: Bool = b == bars - 1 && bars > 1
            var rhythm: [(Int, Int)]
            if isCadence {
                rhythm = style == .sparse ? [(0, 16)] : rng.pick(cadences)
            } else if b == 1 || b == 0 {
                rhythm = motifRhythm
            } else {
                rhythm = rng.pick(pool)
            }
            let pcs: [Int] = chords[firstBar + b].map { (n: Int) -> Int in (n + root) % 12 }
            // Rise through the first half of the phrase, fall back in the second.
            let direction: Int = b < bars / 2 ? 1 : -1
            for (k, r) in rhythm.enumerated() {
                let strong: Bool = r.0 % 8 == 0
                var next: Int
                if b == 1 && k < motifShape.count && !isCadence {
                    // Repeat the motif's contour, starting from a chord tone.
                    if k == 0 {
                        next = nearestChordTone(scaleNotes, pcs: pcs, around: current)
                    } else {
                        next = current + motifShape[k]
                    }
                } else if strong || (isCadence && k == rhythm.count - 1) {
                    let target: Int = current + direction * rng.int(3)
                    next = nearestChordTone(scaleNotes, pcs: pcs, around: Swift.min(Swift.max(target, 0), top))
                } else {
                    let moves: [Int] = [-2, -1, -1, 1, 1, 2, direction, direction]
                    next = current + rng.pick(moves)
                }
                if isCadence && k == rhythm.count - 1 {
                    let tonicPC: Int = endOnTonic ? root % 12 : pcs[rng.int(2) == 0 ? 0 : 1]
                    next = nearestOfClass(scaleNotes, pitchClass: tonicPC, around: next)
                }
                next = Swift.min(Swift.max(next, 0), top)
                if b == 0 { motifShape.append(next - current) }
                let accent: Double = r.0 == 0 ? 0.82 : (strong ? 0.74 : 0.66)
                out.append(MelodyNote(bar: b, step: r.0, length: r.1, index: next, velocity: accent + rng.range(-0.04, 0.04)))
                current = next
            }
            if b == 0, !motifShape.isEmpty { motifShape[0] = 0 }
        }
        start = current
        return out
    }

    public static func nearestChordTone(_ notes: [Int], pcs: [Int], around: Int) -> Int {
        var best: Int = around
        var bestD: Int = 99
        let lo: Int = Swift.max(0, around - 4)
        let hi: Int = Swift.min(notes.count - 1, around + 4)
        if lo > hi { return Swift.min(Swift.max(around, 0), notes.count - 1) }
        for i in lo...hi where pcs.contains(((notes[i] % 12) + 12) % 12) {
            let d: Int = Swift.abs(i - around)
            if d < bestD {
                bestD = d
                best = i
            }
        }
        return best
    }

    public static func nearestOfClass(_ notes: [Int], pitchClass: Int, around: Int) -> Int {
        var best: Int = Swift.min(Swift.max(around, 0), notes.count - 1)
        var bestD: Int = 99
        for (i, n) in notes.enumerated() where ((n % 12) + 12) % 12 == pitchClass {
            let d: Int = Swift.abs(i - around)
            if d < bestD {
                bestD = d
                best = i
            }
        }
        return best
    }

    // MARK: Accompaniment

    public static func chordPattern(_ style: ChordStyle, inst: Instrument, voicing v: [Int], bar: Int, isFinal: Bool, final: Double,
                             time: (Int, Int) -> Double, sixteenth: Double, reverb: Double, rng: inout VideoRandom) -> [ScoreNote] {
        var out: [ScoreNote] = []
        func add(_ step: Int, _ length: Int, _ pitch: Int, _ vel: Double, _ pan: Double = 0) {
            out.append(ScoreNote(time: time(bar, step), duration: Double(length) * sixteenth * 0.95, pitch: Double(pitch), velocity: vel,
                                 instrument: inst, pan: pan, send: reverb))
        }
        if isFinal {
            for (k, n) in v.enumerated() {
                out.append(ScoreNote(time: time(bar, 0) + Double(k) * (style == .strum ? 0.02 : 0), duration: final, pitch: Double(n),
                                     velocity: 0.72, instrument: inst, pan: Double(k - 1) * 0.2, send: reverb))
            }
            if style == .broken || style == .alberti {
                out.append(ScoreNote(time: time(bar, 0), duration: final, pitch: Double(v[0] - 12), velocity: 0.7, instrument: inst, pan: -0.2, send: reverb))
            }
            return out
        }
        switch style {
        case .pad:
            for (k, n) in v.enumerated() { add(0, 16, n, 0.6, Double(k - 1) * 0.3) }
        case .stabs:
            for step in [4, 12] { for n in v { add(step, 2, n, 0.62) } }
        case .broken:
            // Left hand: low root, then the chord broken in eighths.
            let low: Int = v[0] - 12
            let order: [Int] = [low, v[1 % v.count] - 12 + 12, v[2 % v.count], v[1 % v.count]]
            for k in 0..<8 {
                add(k * 2, k == 0 ? 8 : 3, order[k % order.count], k == 0 ? 0.62 : 0.5, -0.15)
            }
        case .alberti:
            let order: [Int] = [v[0], v[2 % v.count], v[1 % v.count], v[2 % v.count]]
            for k in 0..<8 { add(k * 2, 2, order[k % 4] - 12, 0.5, -0.1) }
        case .strum:
            // Down, down-up, up-down-up.
            let pattern: [(Int, Bool)] = [(0, true), (4, true), (6, false), (10, false), (12, true), (14, false)]
            for (step, down) in pattern {
                let order: [Int] = down ? v : v.reversed()
                for (k, n) in order.enumerated() {
                    let t: Double = time(bar, step) + Double(k) * 0.012
                    out.append(ScoreNote(time: t, duration: 2 * sixteenth * 1.6, pitch: Double(n), velocity: down ? 0.6 : 0.45,
                                         instrument: inst, pan: 0.15, send: reverb))
                }
            }
        case .comp:
            let patterns: [[Int]] = [[0, 6, 12], [2, 8, 14], [0, 10], [4, 10, 14]]
            let p: [Int] = rng.pick(patterns)
            for step in p { for n in v { add(step, 3, n, 0.5 + rng.range(-0.05, 0.05), -0.1) } }
        case .power:
            let r: Int = v[0] - 12
            let chordNotes: [Int] = [r, r + 7, r + 12]
            if bar % 4 == 0 {
                for n in chordNotes { add(0, 8, n, 0.75) }
                for k in 4..<8 { for n in chordNotes.prefix(2) { add(k * 2, 1, n, 0.6) } }
            } else {
                for k in 0..<8 { for n in chordNotes.prefix(2) { add(k * 2, 1, n, k % 2 == 0 ? 0.65 : 0.55) } }
            }
        case .pizz:
            for k in 0..<4 {
                let n: Int = v[(k + 1) % v.count]
                add(k * 4 + 2, 1, n, 0.55, k % 2 == 0 ? -0.25 : 0.25)
            }
        case .none:
            break
        }
        return out
    }

    public static func bassPattern(_ style: BassStyle, inst: Instrument, root r: Int, fifth: Int, third: Int, next: Int, bar: Int, isFinal: Bool,
                            tail: Double, time: (Int, Int) -> Double, beat: Double, keyRoot: Int, rng: inout VideoRandom) -> [ScoreNote] {
        var out: [ScoreNote] = []
        let sixteenth: Double = beat / 4
        func add(_ step: Int, _ length: Int, _ pitch: Int, _ vel: Double) {
            out.append(ScoreNote(time: time(bar, step), duration: Double(length) * sixteenth * 0.92, pitch: Double(pitch), velocity: vel,
                                 instrument: inst, pan: 0, send: 0.06))
        }
        if isFinal {
            out.append(ScoreNote(time: time(bar, 0), duration: tail, pitch: Double(style == .drone ? keyRoot : r), velocity: 0.75,
                                 instrument: inst, pan: 0, send: 0.06))
            return out
        }
        switch style {
        case .root:
            add(0, 8, r, 0.72)
            add(8, 6, r, 0.62)
            add(14, 2, fifth, 0.5)
        case .rootFifth:
            add(0, 4, r, 0.75)
            add(4, 4, fifth, 0.6)
            add(8, 4, r, 0.7)
            add(12, 4, fifth - 12 >= 28 ? fifth - 12 : fifth, 0.6)
        case .octave8:
            for k in 0..<8 { add(k * 2, 2, k % 2 == 0 ? r : r + 12, k % 2 == 0 ? 0.72 : 0.6) }
        case .pump:
            for k in 0..<8 { add(k * 2, 2, r, k % 4 == 0 ? 0.75 : 0.6) }
        case .walking:
            // Root, chord tones, then a chromatic step into the next root.
            let approach: Int = next + (rng.int(2) == 0 ? 1 : -1)
            let line: [Int] = [r, rng.int(2) == 0 ? third : fifth, rng.int(2) == 0 ? fifth : r + 12, approach]
            for (k, n) in line.enumerated() { add(k * 4, 4, n, k == 0 ? 0.75 : 0.62) }
        case .chipArp:
            let order: [Int] = [r, r + 12, fifth, r + 12]
            for k in 0..<8 { add(k * 2, 2, order[k % 4], 0.7) }
        case .drone:
            if bar % 2 == 0 { add(0, 32, keyRoot, 0.6) }
        case .none:
            break
        }
        return out
    }

    public static func counterPattern(_ style: CounterStyle, inst: Instrument, voicing v: [Int], bar: Int, time: (Int, Int) -> Double,
                               reverb: Double, rng: inout VideoRandom) -> [ScoreNote] {
        var out: [ScoreNote] = []
        func add(_ step: Int, _ dur: Double, _ pitch: Int, _ vel: Double, _ pan: Double) {
            out.append(ScoreNote(time: time(bar, step), duration: dur, pitch: Double(pitch), velocity: vel, instrument: inst, pan: pan, send: reverb))
        }
        let t16: Double = time(bar, 1) - time(bar, 0)
        switch style {
        case .arp16:
            let up: [Int] = v + [v[0] + 12]
            for k in 0..<16 { add(k, t16 * 0.9, up[k % up.count], k % 4 == 0 ? 0.55 : 0.42, 0.3) }
        case .arp8:
            let order: [Int] = [v[0], v[1 % v.count], v[2 % v.count], v[0] + 12, v[2 % v.count], v[1 % v.count], v[0], v[1 % v.count]]
            for k in 0..<8 { add(k * 2, t16 * 6, order[k], 0.45, -0.3) }
        case .bells:
            if bar % 2 == 1 {
                let picks: [Int] = [v[2 % v.count] + 12, v[0] + 12]
                add(8, t16 * 8, picks[rng.int(2)], 0.4, 0.4)
            }
        case .ostinato:
            let figure: [Int] = [v[0] - 12, v[0] - 12, v[2 % v.count] - 12, v[0] - 12]
            for k in 0..<16 { add(k, t16 * 0.85, figure[k % 4], k % 4 == 0 ? 0.6 : 0.45, -0.25) }
        case .none:
            break
        }
        return out
    }

    // MARK: Drums

    public static func drumPart(_ style: DrumStyle, bars: Int, introBars: Int, time: (Int, Int) -> Double, beat: Double, root: Int,
                         rng: inout VideoRandom) -> [ScoreNote] {
        guard style != .none else { return [] }
        var out: [ScoreNote] = []
        func hit(_ inst: Instrument, _ bar: Int, _ step: Int, _ vel: Double, pitch: Double = 60, pan: Double = 0) {
            out.append(ScoreNote(time: time(bar, step), duration: 0.05, pitch: pitch, velocity: vel, instrument: inst, pan: pan, send: 0.08))
        }
        func pattern(_ inst: Instrument, _ bar: Int, _ text: String, _ vel: Double, pan: Double = 0, pitch: Double = 60) {
            for (step, ch) in text.enumerated() where ch != "." {
                let v: Double = ch == "X" ? Swift.min(vel + 0.2, 1) : (ch == "o" ? vel * 0.55 : vel)
                hit(inst, bar, step, v + rng.range(-0.04, 0.04), pitch: pitch, pan: pan)
            }
        }
        for bar in 0...bars {
            let isFinal: Bool = bar == bars
            let intro: Bool = bar < introBars
            let phraseEnd: Bool = (bar - introBars) % 4 == 3 && bar < bars - 1
            let phraseStart: Bool = (bar - introBars) % 4 == 0 && bar >= introBars
            if isFinal {
                switch style {
                case .chip: hit(.chipKick, bar, 0, 0.9); hit(.chipSnare, bar, 0, 0.7)
                case .jazz, .lofi, .acoustic, .playful, .soft: hit(.kick, bar, 0, 0.6); hit(style == .jazz ? .ride : .hatOpen, bar, 0, 0.5)
                case .heartbeat: hit(.kick, bar, 0, 0.5)
                case .march: hit(.timpani, bar, 0, 0.9, pitch: Double(root - 24)); hit(.crash, bar, 0, 0.7)
                default: hit(.kick, bar, 0, 0.9); hit(.crash, bar, 0, 0.8)
                }
                continue
            }
            switch style {
            case .chip:
                pattern(.chipKick, bar, intro ? "x......." + "x......." : "x.......x.x.....", 0.85)
                if !intro { pattern(.chipSnare, bar, phraseEnd ? "....x.......xxxx" : "....x.......x...", 0.7) }
                pattern(.chipHat, bar, "x.x.x.x.x.x.x.x.", 0.5)
            case .pop:
                pattern(.kick, bar, "x.......x.x.....", 0.85)
                if !intro { pattern(.snare, bar, phraseEnd ? "....x.......x.xx" : "....x.......x...", 0.75) }
                pattern(.hatClosed, bar, intro ? "x...x...x...x..." : "x.x.x.x.x.x.x.xo", 0.55, pan: 0.25)
                if phraseStart && !intro { hit(.crash, bar, 0, 0.6, pan: -0.3) }
            case .rock:
                pattern(.kick, bar, "x.....x.x.....x.", 0.9)
                if !intro { pattern(.snare, bar, "....X.......X...", 0.75) }
                pattern(.hatClosed, bar, "x.x.x.x.x.x.x.x.", 0.55, pan: 0.25)
                if phraseStart { hit(.crash, bar, 0, 0.7, pan: -0.3) }
                if phraseEnd {
                    for (k, p) in [62.0, 62.0, 55.0, 55.0].enumerated() { hit(.tom, bar, 12 + k, 0.7, pitch: p, pan: k < 2 ? 0.3 : -0.3) }
                }
            case .jazz:
                pattern(.ride, bar, "x...x.x.x...x.x.", 0.5, pan: 0.3)
                pattern(.hatClosed, bar, "....x.......x...", 0.4, pan: -0.2)
                pattern(.kick, bar, "o...o...o...o...", 0.4)
                if rng.int(3) == 0 { hit(.snare, bar, 10 + rng.int(4), 0.3) }
            case .lofi:
                pattern(.kick, bar, "x......x..x.....", 0.75)
                pattern(.snare, bar, "....x.......x...", 0.55)
                pattern(.hatClosed, bar, "x.x.x.x.x.x.x.x.", 0.4, pan: 0.2)
            case .electronic:
                pattern(.kick, bar, "x...x...x...x...", 0.9)
                if !intro { pattern(.clap, bar, "....x.......x...", 0.7) }
                pattern(.hatOpen, bar, "..x...x...x...x.", 0.4, pan: 0.2)
                if !intro { pattern(.hatClosed, bar, "x.x.x.x.x.x.x.x.", 0.3, pan: -0.2) }
                if phraseStart && !intro { hit(.crash, bar, 0, 0.55) }
            case .march:
                hit(.timpani, bar, 0, 0.8, pitch: Double(root - 24))
                hit(.timpani, bar, 8, 0.65, pitch: Double(root - 17))
                pattern(.snare, bar, "x.xxx.x.x.xxx.x.", 0.45)
                if phraseStart { hit(.crash, bar, 0, 0.5) }
            case .epic:
                pattern(.taiko, bar, intro ? "x.......x......." : "x..x..x.x.......", 0.8)
                if !intro { pattern(.tom, bar, phraseEnd ? "........x.x.xxxx" : "............x.x.", 0.6, pitch: 50) }
                if phraseStart { hit(.crash, bar, 0, 0.55); hit(.timpani, bar, 0, 0.8, pitch: Double(root - 24)) }
            case .playful:
                pattern(.kick, bar, "x.......x.......", 0.7)
                pattern(.woodblock, bar, "....x.......x...", 0.6, pitch: 84)
                pattern(.woodblock, bar, "..............x.", 0.5, pitch: 91)
                pattern(.shaker, bar, "x.x.x.x.x.x.x.x.", 0.5, pan: 0.3)
            case .acoustic:
                pattern(.kick, bar, "x.......x.......", 0.6)
                pattern(.rim, bar, "....x.......x...", 0.5)
                pattern(.shaker, bar, "xoxoxoxoxoxoxoxo", 0.5, pan: 0.3)
            case .heartbeat:
                if bar % 2 == 0 || bar > bars / 2 { pattern(.kick, bar, "x..x............", 0.55) }
            case .soft:
                if phraseStart { hit(.timpani, bar, 0, 0.55, pitch: Double(root - 24)) }
                if (bar - introBars) % 4 == 3 { pattern(.shaker, bar, "........x.x.x.x.", 0.35) }
            case .none:
                break
            }
        }
        return out
    }

    // MARK: Rendering

    /// Plays the score: a dry mix and a reverb send, ready for the mixer.
    public static func render(_ score: Score, sampleRate: Int, duration: Double, reverb: Double) -> AudioBuffer {
        var dry = AudioBuffer(sampleRate: sampleRate, seconds: duration)
        var send = AudioBuffer(sampleRate: sampleRate, seconds: duration)
        var cache: [String: [Float]] = [:]
        var cached: Int = 0
        let sr: Double = Double(sampleRate)
        for note in score.notes {
            let start: Int = Int((note.time * sr).rounded())
            guard start < dry.frames else { continue }
            let durKey: Int = Int((note.duration * 50).rounded())
            let velKey: Int = Int((note.velocity * 16).rounded())
            let key: String = "\(note.instrument.rawValue)|\(Int(note.pitch.rounded()))|\(durKey)|\(velKey)"
            let samples: [Float]
            if let hit = cache[key] {
                samples = hit
            } else {
                let seed: UInt64 = VideoRandom.seed(key)
                let rendered: [Float] = InstrumentSynth.render(note.instrument, pitch: note.pitch, duration: Double(durKey) / 50,
                                                               velocity: Double(velKey) / 16, sampleRate: sampleRate, seed: seed)
                if note.duration < 1.2 && cached + rendered.count < 6_000_000 {
                    cache[key] = rendered
                    cached += rendered.count
                }
                samples = rendered
            }
            dry.add(samples, at: start, gain: 1, pan: note.pan)
            if note.send > 0.01 { send.add(samples, at: start, gain: note.send, pan: note.pan) }
        }
        if reverb > 0.01 {
            let wet: AudioBuffer = Reverb(sampleRate: sampleRate, roomSize: 0.8, damping: 0.4).process(send, tail: 0)
            dry.add(wet, gain: 1.0)
        }
        return dry
    }
}
