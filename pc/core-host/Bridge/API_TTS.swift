import Foundation

// Text-to-speech front end: English normalisation and the Kokoro G2P (misaki lexicons + vocab).

extension HostState {
    struct KokoroCreateParams: Codable {
        /// misaki dictionaries (e.g. gb_gold.json, gb_silver.json), loaded in order.
        var lexicons: [String]
        /// Kokoro vocab as {"vocab": {char: id}} (a config.json or vocab_index.json path).
        var vocabPath: String?
        var vocab: [String: Int]?
        /// The neural G2P fallback for words the dictionaries miss (the iPad's NeuralG2P):
        /// PeterReid/graphemes_to_phonemes_en_us `model.safetensors` and its `g2p_vocab.json`.
        var g2pModelPath: String?
        var g2pVocabPath: String?
    }
    struct KokoroInfo: Codable { var lexiconEntries: Int; var vocab: Int; var neuralG2P: Bool; var g2pError: String? }
    struct G2PParams: Codable { var h: String; var word: String }
    struct PhonemizeParams: Codable { var h: String; var text: String }
    struct TokensParams: Codable { var h: String; var phonemes: String }
    struct IntsResult: Codable { var value: [Int] }
    struct ChunksParams: Codable { var h: String; var text: String; var maxTokens: Int? }
    struct ChunkDTO: Codable { var text: String; var ids: [Int] }

    func registerTTS() {
        rpc.on("tts.normalize", .pure) { (p: TextParams) in StringResult(value: EnglishNormalizer.normalize(p.text)) }
        rpc.on("tts.sentences", .pure) { (p: TextParams) in KokoroPhonemizer.sentences(p.text) }

        rpc.on("kokoro.create") { [unowned self] (p: KokoroCreateParams) -> Handle in
            let lexicon = PronunciationLexicon()
            for path in p.lexicons {
                try lexicon.load(jsonData: Data(contentsOf: URL(fileURLWithPath: path)))
            }
            var vocab: [Character: Int] = [:]
            if let path = p.vocabPath {
                vocab = try KokoroPhonemizer.loadVocab(jsonData: Data(contentsOf: URL(fileURLWithPath: path)))
            }
            for (k, v) in p.vocab ?? [:] where k.count == 1 { vocab[k.first!] = v }
            guard !vocab.isEmpty else { throw RPCError.invalid("kokoro vocab is empty") }
            let phonemizer = KokoroPhonemizer(lexicon: lexicon, vocab: vocab)
            var g2pError: String?
            if let model = p.g2pModelPath, let g2pVocab = p.g2pVocabPath {
                // Without it the phonemizer still works (rule-based letter-to-sound), as on an iPad
                // whose G2P models failed to load.
                do {
                    let g2p = try NeuralG2P(model: URL(fileURLWithPath: model), vocab: URL(fileURLWithPath: g2pVocab))
                    phonemizer.neuralFallback = { word in g2p.convert(word) }
                } catch {
                    g2pError = "\(error)"
                }
            }
            let handle = self.store("kokoro", phonemizer)
            self.kokoroG2PErrors[handle.h] = g2pError
            return handle
        }
        rpc.on("kokoro.info") { [unowned self] (p: Handle) -> KokoroInfo in
            let k = try self.get(p.h, KokoroPhonemizer.self)
            return KokoroInfo(lexiconEntries: k.lexicon.count, vocab: k.vocab.count, neuralG2P: k.neuralFallback != nil, g2pError: self.kokoroG2PErrors[p.h] ?? nil)
        }
        /// The neural G2P alone (US phonemes, before the GB conversion), for tests and diagnostics.
        rpc.on("kokoro.g2p") { [unowned self] (p: G2PParams) in
            OptionalStringResult(value: try self.get(p.h, KokoroPhonemizer.self).neuralFallback?(p.word))
        }
        rpc.on("kokoro.phonemize") { [unowned self] (p: PhonemizeParams) in
            StringResult(value: try self.get(p.h, KokoroPhonemizer.self).phonemize(p.text))
        }
        rpc.on("kokoro.tokens") { [unowned self] (p: TokensParams) in
            IntsResult(value: try self.get(p.h, KokoroPhonemizer.self).tokenIDs(p.phonemes))
        }
        rpc.on("kokoro.chunks") { [unowned self] (p: ChunksParams) -> [ChunkDTO] in
            let k = try self.get(p.h, KokoroPhonemizer.self)
            return k.chunks(for: p.text, maxTokens: p.maxTokens ?? (KokoroPhonemizer.maxTokens - 2)).map { ChunkDTO(text: $0.text, ids: $0.ids) }
        }
    }
}
