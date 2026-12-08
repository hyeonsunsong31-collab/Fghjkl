// Incremental reader for one streamed JSON object (guided generation output).
//
// It reports the decoded text of top-level string fields as it arrives (so `reply` reaches the chat
// and the voice token by token, like FoundationModels' partially generated snapshots) and the raw
// text of each completed top-level array/object (so `toolCalls` can be acted on the moment it
// closes). Truncated output still yields every field read so far.

export class JsonStreamScanner {
  text = '';
  /** Decoded top-level string values (complete or still growing). */
  readonly strings: Record<string, string> = {};
  /** Raw JSON of completed top-level arrays/objects. */
  readonly values: Record<string, string> = {};
  /** Top-level keys whose value has been completely read. */
  readonly completed = new Set<string>();

  onString?: (key: string, delta: string) => void;
  onValue?: (key: string, raw: string) => void;

  private depth = 0;
  private inString = false;
  private escape = false;
  private unicode: string | null = null;
  private pendingHigh: number | null = null;
  private expectKey = true;
  private keyBuffer = '';
  private currentKey: string | null = null;
  private stringRole: 'key' | 'value' | 'nested' = 'nested';
  private nestedStart = -1;
  private stack: string[] = [];

  feed(chunk: string) {
    const base = this.text.length;
    this.text += chunk;
    let delta = '';
    const flush = () => {
      if (delta && this.currentKey) {
        this.strings[this.currentKey] = (this.strings[this.currentKey] ?? '') + delta;
        this.onString?.(this.currentKey, delta);
      }
      delta = '';
    };
    for (let i = 0; i < chunk.length; i++) {
      const ch = chunk[i];
      if (this.inString) {
        const role = this.stringRole;
        let out = '';
        if (this.unicode !== null) {
          this.unicode += ch;
          if (this.unicode.length < 4) continue;
          const code = parseInt(this.unicode, 16);
          this.unicode = null;
          if (code >= 0xd800 && code <= 0xdbff) { this.pendingHigh = code; continue; }
          if (code >= 0xdc00 && code <= 0xdfff && this.pendingHigh !== null) {
            out = String.fromCharCode(this.pendingHigh, code);
            this.pendingHigh = null;
          } else {
            out = String.fromCharCode(code);
          }
        } else if (this.escape) {
          this.escape = false;
          switch (ch) {
            case 'n': out = '\n'; break;
            case 'r': out = '\r'; break;
            case 't': out = '\t'; break;
            case 'b': out = '\b'; break;
            case 'f': out = '\f'; break;
            case 'u': this.unicode = ''; continue;
            default: out = ch;
          }
        } else if (ch === '\\') {
          this.escape = true;
          continue;
        } else if (ch === '"') {
          this.inString = false;
          if (role === 'key') {
            this.currentKey = this.keyBuffer;
            this.keyBuffer = '';
          } else if (role === 'value') {
            flush();
            if (this.currentKey) {
              this.strings[this.currentKey] ??= '';
              this.completed.add(this.currentKey);
            }
          }
          continue;
        } else {
          out = ch;
        }
        if (role === 'key') this.keyBuffer += out;
        else if (role === 'value') delta += out;
        continue;
      }
      switch (ch) {
        case '"':
          this.inString = true;
          if (this.depth === 1) this.stringRole = this.expectKey ? 'key' : 'value';
          else this.stringRole = 'nested';
          if (this.stringRole === 'key') this.keyBuffer = '';
          break;
        case '{':
        case '[':
          if (this.depth === 1 && !this.expectKey) this.nestedStart = base + i;
          this.stack.push(ch === '{' ? '}' : ']');
          this.depth++;
          if (this.depth === 1) this.expectKey = true;
          break;
        case '}':
        case ']':
          this.stack.pop();
          this.depth--;
          if (this.depth === 1 && this.nestedStart >= 0 && this.currentKey) {
            const raw = this.text.slice(this.nestedStart, base + i + 1);
            this.values[this.currentKey] = raw;
            this.completed.add(this.currentKey);
            this.nestedStart = -1;
            this.onValue?.(this.currentKey, raw);
          }
          break;
        case ':':
          if (this.depth === 1) this.expectKey = false;
          break;
        case ',':
          if (this.depth === 1) { this.expectKey = true; }
          break;
        default:
          break;
      }
    }
    flush();
  }

  /** The whole object: parsed when complete, otherwise rebuilt from what was read. */
  result(): Record<string, unknown> {
    try {
      const v = JSON.parse(this.text);
      if (v && typeof v === 'object') return v as Record<string, unknown>;
    } catch { /* truncated: rebuild below */ }
    const out: Record<string, unknown> = { ...this.strings };
    for (const [k, raw] of Object.entries(this.values)) {
      try { out[k] = JSON.parse(raw); } catch { /* skip */ }
    }
    return out;
  }
}
