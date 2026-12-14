// The CLIP tokenizer SD-Turbo's text encoder reads (OpenCLIP ViT-H/14, as in Stable Diffusion 2.1):
// the text normalised (NFC, one space for any run of white space, lower case), split into words,
// numbers and symbols, each piece's UTF-8 bytes mapped to the byte-level alphabet, then byte-pair
// merged in rank order with "</w>" closing every word — CLIP's simple_tokenizer and the Hugging Face
// fast tokenizer read the same way. Start and end marks go round it, and "!" (id 0, the SD 2.x pad)
// fills it to 77 tokens.

const PIECES = /'s|'t|'re|'ve|'m|'ll|'d|\p{L}+|\p{N}|[^\s\p{L}\p{N}]+/gu;

/** GPT-2's byte-level alphabet: every byte as a printable character. */
function byteAlphabet(): string[] {
  const keep: number[] = [];
  for (let b = 33; b <= 126; b++) keep.push(b);
  for (let b = 161; b <= 172; b++) keep.push(b);
  for (let b = 174; b <= 255; b++) keep.push(b);
  const out: string[] = new Array(256);
  let extra = 0;
  for (let b = 0; b < 256; b++) {
    if (keep.includes(b)) out[b] = String.fromCharCode(b);
    else out[b] = String.fromCharCode(256 + extra++);
  }
  return out;
}

export const START = 49406;
export const END = 49407;
export const PAD = 0;

export class ClipTokenizer {
  private ranks = new Map<string, number>();
  private cache = new Map<string, string[]>();
  private bytes = byteAlphabet();
  private encoder = new TextEncoder();

  constructor(private readonly vocab: Map<string, number>, merges: (string | [string, string])[]) {
    merges.forEach((m, i) => this.ranks.set(typeof m === 'string' ? m : `${m[0]} ${m[1]}`, i));
  }

  /** From a Hugging Face tokenizer.json (BPE model with "</w>" word ends). */
  static fromJSON(text: string): ClipTokenizer {
    const j = JSON.parse(text) as { model: { vocab: Record<string, number>; merges: (string | [string, string])[] } };
    return new ClipTokenizer(new Map(Object.entries(j.model.vocab)), j.model.merges);
  }

  /** The pieces a text is cut into before merging. */
  static pieces(text: string): string[] {
    const normal = text.normalize('NFC').replace(/\s+/g, ' ').toLowerCase();
    return normal.match(PIECES) ?? [];
  }

  /** CLIP's byte-pair merge of one piece (already in the byte-level alphabet). */
  private bpe(piece: string): string[] {
    const hit = this.cache.get(piece);
    if (hit) return hit;
    const chars = [...piece];
    let word = [...chars.slice(0, -1), `${chars[chars.length - 1]}</w>`];
    while (word.length > 1) {
      let best = -1;
      let bestRank = Infinity;
      for (let i = 0; i + 1 < word.length; i++) {
        const r = this.ranks.get(`${word[i]} ${word[i + 1]}`);
        if (r !== undefined && r < bestRank) { bestRank = r; best = i; }
      }
      if (best < 0) break;
      const first = word[best]!;
      const second = word[best + 1]!;
      // Every occurrence of the pair, left to right (simple_tokenizer.bpe).
      const merged: string[] = [];
      for (let i = 0; i < word.length;) {
        if (i + 1 < word.length && word[i] === first && word[i + 1] === second) {
          merged.push(first + second);
          i += 2;
        } else {
          merged.push(word[i]!);
          i += 1;
        }
      }
      word = merged;
    }
    this.cache.set(piece, word);
    return word;
  }

  /** The ids of a text without the start, end and padding. */
  tokens(text: string): number[] {
    const ids: number[] = [];
    for (const piece of ClipTokenizer.pieces(text)) {
      const mapped = [...this.encoder.encode(piece)].map((b) => this.bytes[b]).join('');
      for (const t of this.bpe(mapped)) {
        const id = this.vocab.get(t);
        if (id !== undefined) ids.push(id);
      }
    }
    return ids;
  }

  /** The 77 ids the text encoder takes: start, at most 75 tokens, end, then the pad. */
  encode(text: string, length = 77, pad = PAD): Int32Array {
    const ids = this.tokens(text).slice(0, length - 2);
    const out = new Int32Array(length).fill(pad);
    out[0] = START;
    out.set(ids, 1);
    out[ids.length + 1] = END;
    return out;
  }
}
