import Foundation

/// The neural grapheme-to-phoneme fallback of the iPad app (`NeuralG2P` in Voice/Kokoro/KokoroEngine.swift),
/// used by `KokoroPhonemizer` for words missing from the misaki dictionaries.
///
/// The iPad ran the Core ML conversion (G2PEncoder/G2PDecoder.mlmodelc, Float16) of
/// PeterReid/graphemes_to_phonemes_en_us — a BART with one encoder and one decoder layer, d_model 128,
/// one attention head, FFN 1024, 63 tokens, 64 positions (Apache-2.0). Its weights are byte for byte
/// the Float16 rounding of that model's `model.safetensors`, which this class runs on the CPU with the
/// original's greedy decoding: start token 1, at most 63 steps, stop at 2, keep single-character phonemes.
///
/// The decoder keeps each position's self-attention keys and values instead of re-running the whole
/// prefix every step as the Core ML model did; with causal attention the result is the same.
final class NeuralG2P {
    private struct Linear {
        let weight: [Float]   // [out][in], row-major (PyTorch layout)
        let bias: [Float]
        let inputs: Int
        let outputs: Int
    }
    private struct Norm { let gain: [Float]; let bias: [Float] }
    private struct Attention { let q: Linear; let k: Linear; let v: Linear; let out: Linear }

    static let width = 128
    static let maxPositions = 64
    /// BART's learned positions start at index 2.
    static let positionOffset = 2
    static let bos = 1, eos = 2, unknown = 3

    private let vocabSize: Int
    private let shared: [Float]                 // token embeddings [vocab][width], tied to the output layer
    private let logitsBias: [Float]
    private let encoderPositions: [Float], decoderPositions: [Float]
    private let encoderEmbeddingNorm: Norm, decoderEmbeddingNorm: Norm
    private let encoderAttention: Attention, encoderAttentionNorm: Norm
    private let encoderFC1: Linear, encoderFC2: Linear, encoderFinalNorm: Norm
    private let decoderSelfAttention: Attention, decoderSelfNorm: Norm
    private let decoderCrossAttention: Attention, decoderCrossNorm: Norm
    private let decoderFC1: Linear, decoderFC2: Linear, decoderFinalNorm: Norm

    private var graphemeToID: [String: Int] = [:]
    private var idToPhoneme: [Int: String] = [:]

    enum LoadError: Error, CustomStringConvertible {
        case file(String), tensor(String)
        var description: String {
            switch self {
            case .file(let m): return "G2P model: \(m)"
            case .tensor(let m): return "G2P model: \(m)"
            }
        }
    }

    init(model: URL, vocab: URL) throws {
        let tensors = try Self.loadSafetensors(model)
        func tensor(_ name: String, _ count: Int) throws -> [Float] {
            guard let t = tensors[name] else { throw LoadError.tensor("missing \(name)") }
            guard t.count == count else { throw LoadError.tensor("\(name) has \(t.count) values, expected \(count)") }
            return t
        }
        let w = Self.width
        guard let sharedWeights = tensors["model.shared.weight"], sharedWeights.count % w == 0 else {
            throw LoadError.tensor("missing model.shared.weight")
        }
        vocabSize = sharedWeights.count / w
        shared = sharedWeights
        logitsBias = (try? tensor("final_logits_bias", vocabSize)) ?? [Float](repeating: 0, count: vocabSize)
        let positions = (Self.maxPositions + Self.positionOffset) * w
        encoderPositions = try tensor("model.encoder.embed_positions.weight", positions)
        decoderPositions = try tensor("model.decoder.embed_positions.weight", positions)

        func norm(_ prefix: String) throws -> Norm {
            Norm(gain: try tensor("\(prefix).weight", w), bias: try tensor("\(prefix).bias", w))
        }
        func linear(_ prefix: String, _ inputs: Int, _ outputs: Int) throws -> Linear {
            Linear(weight: try tensor("\(prefix).weight", inputs * outputs), bias: try tensor("\(prefix).bias", outputs), inputs: inputs, outputs: outputs)
        }
        func attention(_ prefix: String) throws -> Attention {
            Attention(q: try linear("\(prefix).q_proj", w, w), k: try linear("\(prefix).k_proj", w, w),
                      v: try linear("\(prefix).v_proj", w, w), out: try linear("\(prefix).out_proj", w, w))
        }
        guard let fc1 = tensors["model.encoder.layers.0.fc1.bias"], fc1.count > 0 else { throw LoadError.tensor("missing the encoder FFN") }
        let ffn = fc1.count

        encoderEmbeddingNorm = try norm("model.encoder.layernorm_embedding")
        encoderAttention = try attention("model.encoder.layers.0.self_attn")
        encoderAttentionNorm = try norm("model.encoder.layers.0.self_attn_layer_norm")
        encoderFC1 = try linear("model.encoder.layers.0.fc1", w, ffn)
        encoderFC2 = try linear("model.encoder.layers.0.fc2", ffn, w)
        encoderFinalNorm = try norm("model.encoder.layers.0.final_layer_norm")

        decoderEmbeddingNorm = try norm("model.decoder.layernorm_embedding")
        decoderSelfAttention = try attention("model.decoder.layers.0.self_attn")
        decoderSelfNorm = try norm("model.decoder.layers.0.self_attn_layer_norm")
        decoderCrossAttention = try attention("model.decoder.layers.0.encoder_attn")
        decoderCrossNorm = try norm("model.decoder.layers.0.encoder_attn_layer_norm")
        decoderFC1 = try linear("model.decoder.layers.0.fc1", w, ffn)
        decoderFC2 = try linear("model.decoder.layers.0.fc2", ffn, w)
        decoderFinalNorm = try norm("model.decoder.layers.0.final_layer_norm")

        // g2p_vocab.json: {"grapheme_to_id": {char: id}, "id_to_phoneme": {"id": char}, ...}
        guard let data = try? Data(contentsOf: vocab),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LoadError.file("cannot read \(vocab.lastPathComponent)")
        }
        for (k, v) in (obj["grapheme_to_id"] as? [String: Any]) ?? [:] {
            if let n = Self.int(v) { graphemeToID[k] = n }
        }
        for (k, v) in (obj["id_to_phoneme"] as? [String: Any]) ?? [:] {
            if let i = Int(k), let p = v as? String { idToPhoneme[i] = p }
        }
        guard !graphemeToID.isEmpty, !idToPhoneme.isEmpty else { throw LoadError.file("\(vocab.lastPathComponent) has no vocabulary") }
    }

    // MARK: The original's decoding (KokoroEngine.swift, NeuralG2P.convert)

    /// Greedy decoding; returns US-style misaki phonemes (the phonemizer converts them to GB).
    func convert(_ word: String) -> String? {
        guard word.count < 60 else { return nil }
        let ids = graphemeIDs(word)
        let encoded = encode(ids)
        let crossKeys = project(encoded, rows: ids.count, decoderCrossAttention.k)
        let crossValues = project(encoded, rows: ids.count, decoderCrossAttention.v)
        var cache = Cache()
        var decoded: [Int] = [Self.bos]
        var logits = step(token: Self.bos, position: 0, cache: &cache, crossKeys: crossKeys, crossValues: crossValues, sourceLength: ids.count)
        for _ in 0..<63 {
            let next = Self.argmax(logits)
            guard next != Self.eos else { break }
            decoded.append(next)
            guard decoded.count < Self.maxPositions else { break }
            logits = step(token: next, position: decoded.count - 1, cache: &cache, crossKeys: crossKeys, crossValues: crossValues, sourceLength: ids.count)
        }
        var out = ""
        for token in decoded.dropFirst() {
            guard let phoneme = idToPhoneme[token], phoneme.count == 1 else { continue }
            out += phoneme
        }
        return out.isEmpty ? nil : out
    }

    private func graphemeIDs(_ word: String) -> [Int] {
        var ids = [Self.bos]
        for ch in word {
            let s = String(ch)
            ids.append(graphemeToID[s] ?? graphemeToID[s.lowercased()] ?? Self.unknown)
        }
        ids.append(Self.eos)
        return ids
    }

    /// The first maximum wins, as in the original.
    private static func argmax(_ values: [Float]) -> Int {
        var best = 0
        var bestValue = -Float.infinity
        for (i, v) in values.enumerated() where v > bestValue { best = i; bestValue = v }
        return best
    }

    // MARK: BART (Hugging Face BartForConditionalGeneration, post-layer-norm)

    private func embed(_ token: Int, position: Int, _ positions: [Float]) -> [Float] {
        let w = Self.width
        let t = max(0, min(vocabSize - 1, token)) * w
        let p = (position + Self.positionOffset) * w
        var x = [Float](repeating: 0, count: w)
        for i in 0..<w { x[i] = shared[t + i] + positions[p + i] }
        return x
    }

    private func encode(_ ids: [Int]) -> [Float] {
        let w = Self.width, n = ids.count
        var h = [Float]()
        h.reserveCapacity(n * w)
        for (i, id) in ids.enumerated() { h += normed(embed(id, position: i, encoderPositions), encoderEmbeddingNorm) }
        // Self-attention (no padding: one word).
        let q = project(h, rows: n, encoderAttention.q)
        let k = project(h, rows: n, encoderAttention.k)
        let v = project(h, rows: n, encoderAttention.v)
        var attended = [Float](repeating: 0, count: n * w)
        for r in 0..<n {
            let row = attend(Array(q[r * w..<(r + 1) * w]), keys: k, values: v, count: n)
            for i in 0..<w { attended[r * w + i] = row[i] }
        }
        let attnOut = project(attended, rows: n, encoderAttention.out)
        var out = [Float](repeating: 0, count: n * w)
        for r in 0..<n {
            var x = [Float](repeating: 0, count: w)
            for i in 0..<w { x[i] = h[r * w + i] + attnOut[r * w + i] }
            x = normed(x, encoderAttentionNorm)
            x = feedForward(x, encoderFC1, encoderFC2, encoderFinalNorm)
            for i in 0..<w { out[r * w + i] = x[i] }
        }
        return out
    }

    private struct Cache { var keys: [Float] = []; var values: [Float] = [] }

    /// One decoder position: returns the logits for the next token.
    private func step(token: Int, position: Int, cache: inout Cache, crossKeys: [Float], crossValues: [Float], sourceLength: Int) -> [Float] {
        let w = Self.width
        let x0 = normed(embed(token, position: position, decoderPositions), decoderEmbeddingNorm)
        // Causal self-attention over the positions so far (this one included).
        cache.keys += apply(decoderSelfAttention.k, x0)
        cache.values += apply(decoderSelfAttention.v, x0)
        let selfAttended = apply(decoderSelfAttention.out, attend(apply(decoderSelfAttention.q, x0), keys: cache.keys, values: cache.values, count: position + 1))
        var x = [Float](repeating: 0, count: w)
        for i in 0..<w { x[i] = x0[i] + selfAttended[i] }
        x = normed(x, decoderSelfNorm)
        // Cross-attention over the encoded word.
        let crossAttended = apply(decoderCrossAttention.out, attend(apply(decoderCrossAttention.q, x), keys: crossKeys, values: crossValues, count: sourceLength))
        var y = [Float](repeating: 0, count: w)
        for i in 0..<w { y[i] = x[i] + crossAttended[i] }
        y = normed(y, decoderCrossNorm)
        let z = feedForward(y, decoderFC1, decoderFC2, decoderFinalNorm)
        // Tied output layer + final_logits_bias.
        var logits = [Float](repeating: 0, count: vocabSize)
        for t in 0..<vocabSize {
            var s: Float = logitsBias[t]
            let base = t * w
            for i in 0..<w { s += z[i] * shared[base + i] }
            logits[t] = s
        }
        return logits
    }

    /// Single-head scaled dot-product attention of one query over `count` keys/values (rows of width 128).
    private func attend(_ query: [Float], keys: [Float], values: [Float], count: Int) -> [Float] {
        let w = Self.width
        let scale = 1 / Float(w).squareRoot()   // head_dim^-0.5, applied to the query as BART does
        var scores = [Float](repeating: 0, count: count)
        var maxScore = -Float.infinity
        for j in 0..<count {
            var s: Float = 0
            let base = j * w
            for i in 0..<w { s += (query[i] * scale) * keys[base + i] }
            scores[j] = s
            maxScore = max(maxScore, s)
        }
        var total: Float = 0
        for j in 0..<count { scores[j] = expf(scores[j] - maxScore); total += scores[j] }
        var out = [Float](repeating: 0, count: w)
        for j in 0..<count {
            let p = scores[j] / total
            let base = j * w
            for i in 0..<w { out[i] += p * values[base + i] }
        }
        return out
    }

    private func feedForward(_ x: [Float], _ fc1: Linear, _ fc2: Linear, _ norm: Norm) -> [Float] {
        var hidden = apply(fc1, x)
        for i in 0..<hidden.count { hidden[i] = Self.gelu(hidden[i]) }
        let out = apply(fc2, hidden)
        var y = [Float](repeating: 0, count: x.count)
        for i in 0..<x.count { y[i] = x[i] + out[i] }
        return normed(y, norm)
    }

    private func apply(_ l: Linear, _ x: [Float]) -> [Float] {
        var y = l.bias
        l.weight.withUnsafeBufferPointer { wp in
            x.withUnsafeBufferPointer { xp in
                for o in 0..<l.outputs {
                    var s: Float = 0
                    let base = o * l.inputs
                    for i in 0..<l.inputs { s += wp[base + i] * xp[i] }
                    y[o] += s
                }
            }
        }
        return y
    }

    private func project(_ rows: [Float], rows n: Int, _ l: Linear) -> [Float] {
        var out = [Float]()
        out.reserveCapacity(n * l.outputs)
        for r in 0..<n { out += apply(l, Array(rows[r * l.inputs..<(r + 1) * l.inputs])) }
        return out
    }

    /// PyTorch LayerNorm (biased variance, eps 1e-5).
    private func normed(_ x: [Float], _ n: Norm) -> [Float] {
        let count = Float(x.count)
        var mean: Float = 0
        for v in x { mean += v }
        mean /= count
        var variance: Float = 0
        for v in x { variance += (v - mean) * (v - mean) }
        variance /= count
        let inv = 1 / (variance + 1e-5).squareRoot()
        var y = [Float](repeating: 0, count: x.count)
        for i in 0..<x.count { y[i] = (x[i] - mean) * inv * n.gain[i] + n.bias[i] }
        return y
    }

    /// Exact GELU (BART's "gelu": x·Φ(x)).
    static func gelu(_ x: Float) -> Float { 0.5 * x * (1 + erf(x / Float(2).squareRoot())) }

    /// erf with a fractional error below 1.2e-7 (Numerical Recipes' erfc, Chebyshev fit).
    static func erf(_ x: Float) -> Float {
        let z = abs(Double(x))
        let t = 1 / (1 + 0.5 * z)
        let poly = -z * z - 1.26551223 + t * (1.00002368 + t * (0.37409196 + t * (0.09678418 + t * (-0.18628806
            + t * (0.27886807 + t * (-1.13520398 + t * (1.48851587 + t * (-0.82215223 + t * 0.17087277))))))))
        let e = 1 - t * exp(poly)
        return Float(x >= 0 ? e : -e)
    }

    // MARK: Files

    private static func int(_ v: Any) -> Int? {
        if let n = v as? Int { return n }
        if let n = v as? NSNumber { return n.intValue }
        if let d = v as? Double { return Int(d) }
        return nil
    }

    /// Float32 tensors of a .safetensors file (8-byte little-endian header length, JSON header, data).
    static func loadSafetensors(_ url: URL) throws -> [String: [Float]] {
        guard let data = try? Data(contentsOf: url) else { throw LoadError.file("cannot read \(url.lastPathComponent)") }
        guard data.count >= 8 else { throw LoadError.file("\(url.lastPathComponent) is too short") }
        var headerLength: UInt64 = 0
        for i in 0..<8 { headerLength |= UInt64(data[data.startIndex + i]) << (8 * UInt64(i)) }
        let headerStart = data.startIndex + 8
        guard headerLength < UInt64(data.count - 8),
              let header = try? JSONSerialization.jsonObject(with: data.subdata(in: headerStart..<headerStart + Int(headerLength))) as? [String: Any] else {
            throw LoadError.file("\(url.lastPathComponent) has no readable header")
        }
        let base = headerStart + Int(headerLength)
        var out: [String: [Float]] = [:]
        for (name, value) in header where name != "__metadata__" {
            guard let info = value as? [String: Any], let dtype = info["dtype"] as? String,
                  let offsets = (info["data_offsets"] as? [Any])?.compactMap(int), offsets.count == 2 else { continue }
            guard dtype == "F32" else { throw LoadError.tensor("\(name) is \(dtype), expected F32") }
            let start = base + offsets[0], end = base + offsets[1]
            guard start <= end, end <= data.endIndex, (end - start) % 4 == 0 else { throw LoadError.tensor("\(name) is out of range") }
            var floats = [Float](repeating: 0, count: (end - start) / 4)
            data.subdata(in: start..<end).withUnsafeBytes { raw in
                for i in 0..<floats.count {
                    floats[i] = Float(bitPattern: raw.loadUnaligned(fromByteOffset: i * 4, as: UInt32.self).littleEndian)
                }
            }
            out[name] = floats
        }
        return out
    }
}
