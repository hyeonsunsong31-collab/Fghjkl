// Port of Core/LM/ChatTemplate.swift: Qwen tool-call parsing, markup stripping and the streaming
// filter that hides <think>…</think> and <tool_call>…</tool_call> from the chat and from speech.

export interface ParsedToolCall { name: string; arguments: Record<string, string> }

/** Extract `<tool_call>{...}</tool_call>` blocks. */
export function toolCalls(text: string): ParsedToolCall[] {
  const calls: ParsedToolCall[] = [];
  let rest = text;
  for (;;) {
    const open = rest.indexOf('<tool_call>');
    if (open < 0) break;
    const after = rest.slice(open + '<tool_call>'.length);
    const close = after.indexOf('</tool_call>');
    if (close < 0) break;
    const json = after.slice(0, close).trim();
    try {
      const obj = JSON.parse(json);
      if (obj && typeof obj.name === 'string') {
        const args: Record<string, string> = {};
        for (const [k, v] of Object.entries(obj.arguments ?? {})) args[k] = typeof v === 'string' ? v : JSON.stringify(v);
        calls.push({ name: obj.name, arguments: args });
      }
    } catch { /* not JSON: skipped, as the original does */ }
    rest = after.slice(close + '</tool_call>'.length);
  }
  return calls;
}

/** Remove thinking/tool markup and special tokens from a reply. */
export function stripMarkup(text: string): string {
  let s = text;
  for (const [open, close] of [['<think>', '</think>'], ['<tool_call>', '</tool_call>']] as const) {
    for (;;) {
      const a = s.indexOf(open);
      if (a < 0) break;
      const b = s.indexOf(close, a + open.length);
      s = b >= 0 ? s.slice(0, a) + s.slice(b + close.length) : s.slice(0, a);
    }
  }
  for (const token of ['<|im_end|>', '<|im_start|>', '<|endoftext|>', '</think>']) s = s.split(token).join('');
  return s.trim();
}

/** Streaming filter that hides `<think>…</think>` and `<tool_call>…</tool_call>`. */
export class ThinkFilter {
  private buffer = '';
  private hiddenUntil: string | null = null;

  feed(piece: string): string {
    this.buffer += piece;
    let out = '';
    while (this.buffer.length) {
      if (this.hiddenUntil) {
        const end = this.hiddenUntil;
        const r = this.buffer.indexOf(end);
        if (r < 0) {
          // Keep only a tail that could contain the start of the end tag.
          if (this.buffer.length > end.length) this.buffer = this.buffer.slice(-end.length);
          return out;
        }
        this.buffer = this.buffer.slice(r + end.length);
        this.hiddenUntil = null;
        continue;
      }
      let earliest: { at: number; open: string; close: string } | null = null;
      for (const [open, close] of [['<think>', '</think>'], ['<tool_call>', '</tool_call>']]) {
        const r = this.buffer.indexOf(open);
        if (r >= 0 && (!earliest || r < earliest.at)) earliest = { at: r, open, close };
      }
      if (earliest) {
        out += this.buffer.slice(0, earliest.at);
        this.buffer = this.buffer.slice(earliest.at + earliest.open.length);
        this.hiddenUntil = earliest.close;
        continue;
      }
      // Hold back a possible partial tag at the end.
      const lt = this.buffer.lastIndexOf('<');
      if (lt >= 0 && this.buffer.length - lt < 12) {
        out += this.buffer.slice(0, lt);
        this.buffer = this.buffer.slice(lt);
        return out.split('<|im_end|>').join('');
      }
      out += this.buffer;
      this.buffer = '';
    }
    return out.split('<|im_end|>').join('');
  }
}
