import Foundation

// Text-to-speech front end: English normalisation and the Kokoro G2P (misaki lexicons + vocab).

extension HostState {
    struct KokoroCreateParams: Codable {
        /// misaki dictionaries (e.g. gb_gold.json, gb_silver.json), loaded in order.
        var lexicons: [String]
        /// Kokoro vocab as {"vocab": {char: id}} (a config.json or vocab_index.json path).
        var vocabPath: String?
        var vocab: [String: Int]?
    }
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
            return self.store("kokoro", KokoroPhonemizer(lexicon: lexicon, vocab: vocab))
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
