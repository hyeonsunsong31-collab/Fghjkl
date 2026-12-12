import Foundation

/// What one utterance's voice sounds like, in a few numbers: the long-term shape of its
/// spectrum (mean mel-cepstrum, which follows the speaker's vocal tract rather than the words)
/// and its pitch. Used to tell the voice that usually talks to Kyora from other voices in the
/// room (another person, the television), never to identify anyone.
public struct VoiceFeatures: Codable, Equatable {
    /// Mean mel-cepstral coefficients c1…c12 (c0, the loudness, is left out).
    public var cepstrum: [Double]
    /// Median pitch of the voiced frames in Hz (0 when none were voiced).
    public var pitchHz: Double
    /// Spread of the pitch (interquartile range in semitones).
    public var pitchSpread: Double
    /// Seconds of voiced speech measured.
    public var voicedSeconds: Double
    /// Average level of the speech frames (dBFS).
    public var levelDB: Double

    /// The numbers compared between voices: the cepstrum, then the pitch in semitones above
    /// 100 Hz and its spread.
    public var vector: [Double] {
        let semitones: Double = pitchHz > 0 ? 12 * log2(pitchHz / 100) : 0
        return cepstrum + [semitones, pitchSpread]
    }

    public init(cepstrum: [Double], pitchHz: Double, pitchSpread: Double, voicedSeconds: Double, levelDB: Double) {
        self.cepstrum = cepstrum
        self.pitchHz = pitchHz
        self.pitchSpread = pitchSpread
        self.voicedSeconds = voicedSeconds
        self.levelDB = levelDB
    }
}

/// Measures `VoiceFeatures` from 16 kHz mono samples (pure Swift, no frameworks).
public enum VoiceAnalyzer {
    public static let sampleRate: Double = 16_000
    public static let fftSize = 512
    public static let frameLength = 400   // 25 ms
    public static let hop = 320           // 20 ms
    public static let melBands = 26
    public static let coefficients = 12
    /// At most this much speech is analysed (the rest adds nothing and costs time).
    public static let maxSeconds: Double = 6

    /// Linear-interpolation resampling to 16 kHz, after a box filter against aliasing.
    public static func resample(_ samples: [Float], from rate: Double) -> [Float] {
        guard rate > 0, !samples.isEmpty else { return [] }
        if abs(rate - sampleRate) < 1 { return samples }
        let ratio: Double = rate / sampleRate
        var source: [Float] = samples
        if ratio > 1.5 {
            // Average over about one output period (a crude low-pass).
            let width: Int = max(1, Int(ratio.rounded()))
            var filtered = [Float](repeating: 0, count: samples.count)
            var sum: Float = 0
            for i in 0..<samples.count {
                sum += samples[i]
                if i >= width { sum -= samples[i - width] }
                filtered[i] = sum / Float(min(i + 1, width))
            }
            source = filtered
        }
        let count: Int = Int(Double(source.count) / ratio)
        var out = [Float](repeating: 0, count: max(0, count))
        for i in 0..<out.count {
            let position: Double = Double(i) * ratio
            let j: Int = Int(position)
            let fraction: Float = Float(position - Double(j))
            let a: Float = source[min(j, source.count - 1)]
            let b: Float = source[min(j + 1, source.count - 1)]
            out[i] = a + (b - a) * fraction
        }
        return out
    }

    /// The features of one utterance; nil when there is less than about 0.4 s of voiced speech.
    public static func features(_ input: [Float]) -> VoiceFeatures? {
        let limit: Int = Int(maxSeconds * sampleRate)
        let samples: [Float] = input.count > limit ? Array(input.suffix(limit)) : input
        guard samples.count >= frameLength * 4 else { return nil }

        // Frame energies, to keep only the speech frames.
        var starts: [Int] = []
        var energies: [Double] = []
        var start = 0
        while start + frameLength <= samples.count {
            var sum: Double = 0
            for i in start..<(start + frameLength) {
                let v = Double(samples[i])
                sum += v * v
            }
            starts.append(start)
            energies.append(10 * log10(max(sum / Double(frameLength), 1e-12)))
            start += hop
        }
        guard let loudest = energies.max() else { return nil }
        let floor: Double = max(loudest - 30, -70)

        let bank = melBank
        var cepstralSum = [Double](repeating: 0, count: coefficients)
        var speechFrames = 0
        var levelSum: Double = 0
        var pitches: [Double] = []
        var re = [Double](repeating: 0, count: fftSize)
        var im = [Double](repeating: 0, count: fftSize)
        let window = hamming
        for (index, frameStart) in starts.enumerated() where energies[index] > floor {
            speechFrames += 1
            levelSum += energies[index]
            // Pre-emphasis and window.
            for i in 0..<fftSize {
                if i < frameLength {
                    let n = frameStart + i
                    let previous: Float = n > 0 ? samples[n - 1] : 0
                    re[i] = Double(samples[n] - 0.97 * previous) * window[i]
                } else {
                    re[i] = 0
                }
                im[i] = 0
            }
            fft(&re, &im)
            var logMel = [Double](repeating: 0, count: melBands)
            for (m, filter) in bank.enumerated() {
                var e: Double = 0
                for (bin, weight) in filter {
                    e += (re[bin] * re[bin] + im[bin] * im[bin]) * weight
                }
                logMel[m] = log(max(e, 1e-10))
            }
            // Orthonormal DCT-II.
            let scale: Double = (2 / Double(melBands)).squareRoot()
            for k in 1...coefficients {
                var c: Double = 0
                for m in 0..<melBands {
                    c += logMel[m] * cos(Double.pi * Double(k) * (Double(m) + 0.5) / Double(melBands))
                }
                cepstralSum[k - 1] += c * scale
            }
            // Pitch every other frame (40 ms apart is plenty).
            if index % 2 == 0, let f0 = pitch(samples, at: frameStart) { pitches.append(f0) }
        }
        guard speechFrames >= 20 else { return nil }
        let cepstrum: [Double] = cepstralSum.map { $0 / Double(speechFrames) }
        pitches.sort()
        var median: Double = 0
        var spread: Double = 0
        if pitches.count >= 5 {
            median = pitches[pitches.count / 2]
            let q1: Double = pitches[pitches.count / 4]
            let q3: Double = pitches[(pitches.count * 3) / 4]
            spread = 12 * log2(max(q3, 1) / max(q1, 1))
        }
        let seconds: Double = Double(speechFrames * hop) / sampleRate
        guard seconds >= 0.4 else { return nil }
        return VoiceFeatures(cepstrum: cepstrum, pitchHz: median, pitchSpread: spread, voicedSeconds: seconds,
                             levelDB: levelSum / Double(speechFrames))
    }

    /// Pitch at `start` by normalised autocorrelation of a 40 ms frame at 8 kHz (60–400 Hz).
    public static func pitch(_ samples: [Float], at start: Int) -> Double? {
        let length = 320      // 40 ms at 8 kHz
        guard start + length * 2 <= samples.count else { return nil }
        var x = [Double](repeating: 0, count: length)
        var mean: Double = 0
        for i in 0..<length {
            let a = Double(samples[start + 2 * i])
            let b = Double(samples[start + 2 * i + 1])
            x[i] = (a + b) * 0.5
            mean += x[i]
        }
        mean /= Double(length)
        var energy: Double = 0
        for i in 0..<length {
            x[i] -= mean
            energy += x[i] * x[i]
        }
        guard energy > 1e-6 else { return nil }
        let minLag = 20     // 400 Hz at 8 kHz
        let maxLag = 133    // 60 Hz
        var r = [Double](repeating: 0, count: maxLag + 2)
        var best: Double = 0
        for lag in minLag...(maxLag + 1) {
            var sum: Double = 0
            var e1: Double = 0
            var e2: Double = 0
            let n = length - lag
            for i in 0..<n {
                let a = x[i]
                let b = x[i + lag]
                sum += a * b
                e1 += a * a
                e2 += b * b
            }
            let value: Double = sum / max(1e-12, (e1 * e2).squareRoot())
            r[lag] = value
            if lag <= maxLag && value > best { best = value }
        }
        guard best > 0.5 else { return nil }
        // The shortest lag close to the best one avoids octave errors (a period's multiples also correlate).
        var chosen = minLag
        for lag in minLag...maxLag where r[lag] >= best * 0.9 && r[lag] >= r[lag - 1] && r[lag] >= r[lag + 1] {
            chosen = lag
            break
        }
        // Parabolic interpolation around the peak.
        let a: Double = r[chosen - 1]
        let b: Double = r[chosen]
        let c: Double = r[chosen + 1]
        let denominator: Double = a - 2 * b + c
        let offset: Double = abs(denominator) > 1e-9 ? 0.5 * (a - c) / denominator : 0
        let period: Double = Double(chosen) + max(-0.5, min(0.5, offset))
        return 8000 / period
    }

    // MARK: Building blocks

    public static let hamming: [Double] = (0..<frameLength).map { (i: Int) -> Double in
        let phase: Double = 2 * Double.pi * Double(i) / Double(frameLength - 1)
        return 0.54 - 0.46 * cos(phase)
    }

    /// Triangular mel filters (80–7600 Hz) as sparse (bin, weight) lists.
    public static let melBank: [[(Int, Double)]] = {
        func mel(_ hz: Double) -> Double { 2595 * log10(1 + hz / 700) }
        func hz(_ mel: Double) -> Double { 700 * (pow(10, mel / 2595) - 1) }
        let low: Double = mel(80)
        let high: Double = mel(7600)
        let points: [Double] = (0..<(melBands + 2)).map { hz(low + (high - low) * Double($0) / Double(melBands + 1)) }
        let binHz: Double = sampleRate / Double(fftSize)
        var bank: [[(Int, Double)]] = []
        for m in 1...melBands {
            let left: Double = points[m - 1]
            let center: Double = points[m]
            let right: Double = points[m + 1]
            var filter: [(Int, Double)] = []
            for bin in 0...(fftSize / 2) {
                let f: Double = Double(bin) * binHz
                var w: Double = 0
                if f > left && f <= center { w = (f - left) / (center - left) }
                else if f > center && f < right { w = (right - f) / (right - center) }
                if w > 0 { filter.append((bin, w)) }
            }
            bank.append(filter)
        }
        return bank
    }()

    private static let bitReversal: [Int] = {
        let bits = Int(log2(Double(fftSize)))
        return (0..<fftSize).map { (i: Int) -> Int in
            var r = 0
            var v = i
            for _ in 0..<bits {
                r = (r << 1) | (v & 1)
                v >>= 1
            }
            return r
        }
    }()

    private static let twiddles: [(Double, Double)] = (0..<(fftSize / 2)).map {
        let angle: Double = -2 * Double.pi * Double($0) / Double(fftSize)
        return (cos(angle), sin(angle))
    }

    /// In-place iterative radix-2 FFT of length `fftSize`.
    public static func fft(_ re: inout [Double], _ im: inout [Double]) {
        let n = fftSize
        for i in 0..<n {
            let j = bitReversal[i]
            if j > i {
                re.swapAt(i, j)
                im.swapAt(i, j)
            }
        }
        var size = 2
        while size <= n {
            let half = size / 2
            let step = n / size
            var start = 0
            while start < n {
                for k in 0..<half {
                    let (wr, wi) = twiddles[k * step]
                    let a = start + k
                    let b = a + half
                    let tr: Double = re[b] * wr - im[b] * wi
                    let ti: Double = re[b] * wi + im[b] * wr
                    re[b] = re[a] - tr
                    im[b] = im[a] - ti
                    re[a] += tr
                    im[a] += ti
                }
                start += size
            }
            size *= 2
        }
    }
}

/// The voice that talks to Kyora, learned from utterances known to be the user's (the wake
/// phrase, speech that names Kyora, push-to-talk): a running mean and variance of each number.
public struct VoiceProfile: Codable, Equatable {
    public var count = 0
    public var mean: [Double] = []
    /// Running (population) variance of each number, over about the last 50 utterances.
    public var spread: [Double] = []

    /// Utterance-to-utterance variation of one speaker, assumed until enough has been heard.
    public static let priorVariance: [Double] = [4.0, 2.25, 2.25, 1.0, 1.0, 1.0, 0.64, 0.64, 0.64, 0.49, 0.49, 0.49, 4.0, 2.25]
    public static let priorWeight: Double = 4
    /// How much each number counts when comparing voices (pitch counts most).
    public static let dimensionWeight: [Double] = [1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 4, 0.5]
    /// Older utterances fade after this many (a cold, another room, another microphone).
    public static let window = 50

    public var isReady: Bool { count >= 3 }

    public mutating func add(_ features: VoiceFeatures) {
        let v: [Double] = features.vector
        guard features.pitchHz > 0, v.count == Self.priorVariance.count else { return }
        if mean.count != v.count {
            mean = v
            spread = [Double](repeating: 0, count: v.count)
            count = 1
            return
        }
        // Exact running mean and variance for the first `window` utterances, then exponential.
        let n: Double = Double(min(count + 1, Self.window))
        let alpha: Double = 1 / n
        for i in 0..<v.count {
            let diff: Double = v[i] - mean[i]
            let increment: Double = alpha * diff
            mean[i] += increment
            spread[i] = (1 - alpha) * (spread[i] + diff * increment)
        }
        count += 1
    }

    public func variance(_ i: Int) -> Double {
        let n: Double = Double(min(count, Self.window))
        let observed: Double = n > 1 ? spread[i] * n / (n - 1) : Self.priorVariance[i]
        return (n * observed + Self.priorWeight * Self.priorVariance[i]) / (n + Self.priorWeight)
    }

    /// Weighted mean squared z-score of an utterance against the profile (about 1 for the same voice).
    public func distance(_ features: VoiceFeatures) -> Double? {
        guard isReady, features.pitchHz > 0 else { return nil }
        let v: [Double] = features.vector
        guard v.count == mean.count else { return nil }
        var sum: Double = 0
        var weights: Double = 0
        for i in 0..<v.count {
            let d: Double = v[i] - mean[i]
            let w: Double = Self.dimensionWeight[i]
            sum += w * d * d / max(variance(i), 1e-6)
            weights += w
        }
        return sum / weights
    }

    /// 0…1: how much an utterance sounds like this voice (nil until three utterances were learned).
    public func similarity(_ features: VoiceFeatures) -> Double? {
        guard let d = distance(features) else { return nil }
        // About 1 for the same voice; clearly different voices measure 5 and more.
        return 1 / (1 + exp(2.0 * (d - 2.5)))
    }

    /// Do two utterances sound like different people? (Compared with this profile's spread.)
    public func differentSpeakers(_ a: VoiceFeatures, _ b: VoiceFeatures) -> Bool {
        guard a.pitchHz > 0, b.pitchHz > 0 else { return false }
        let va: [Double] = a.vector
        let vb: [Double] = b.vector
        guard va.count == vb.count, va.count == Self.priorVariance.count else { return false }
        var sum: Double = 0
        var weights: Double = 0
        for i in 0..<va.count {
            let d: Double = va[i] - vb[i]
            let variance: Double = isReady ? self.variance(i) : Self.priorVariance[i]
            let w: Double = Self.dimensionWeight[i]
            // Two noisy measurements: twice the variance.
            sum += w * d * d / max(2 * variance, 1e-6)
            weights += w
        }
        return sum / weights > 2
    }

    public init(count: Int = 0, mean: [Double] = [], spread: [Double] = []) {
        self.count = count
        self.mean = mean
        self.spread = spread
    }
}
