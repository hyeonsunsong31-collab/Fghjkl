// The streamed GeneratedReply: `reply` reaches the chat and the voice as it is generated.
import { describe, expect, it } from 'vitest';
import { JsonStreamScanner } from '../src/main/llm/jsonStream';

function scanInPieces(json: string, size: number) {
  const scanner = new JsonStreamScanner();
  const deltas: string[] = [];
  const values: Record<string, string> = {};
  scanner.onString = (key, delta) => { if (key === 'reply') deltas.push(delta); };
  scanner.onValue = (key, raw) => { values[key] = raw; };
  for (let i = 0; i < json.length; i += size) scanner.feed(json.slice(i, i + size));
  return { scanner, deltas, values };
}

describe('JSON stream scanner', () => {
  const reply = { reply: 'Opening the 3D space, sir. "Quoted" \\ ✓ 한국어 😀', errorExplanation: null, options: [{ title: 'a', detail: 'b' }], toolCalls: [{ name: 'run_command', arguments: { command: 'open 3D' } }] };
  const json = JSON.stringify(reply).replace('😀', '\\ud83d\\ude00').replace('✓', '\\u2713');

  for (const size of [1, 2, 3, 7, 64, json.length]) {
    it(`decodes the reply and the arrays in pieces of ${size}`, () => {
      const { scanner, deltas, values } = scanInPieces(json, size);
      expect(deltas.join('')).toBe(reply.reply);
      expect(scanner.strings.reply).toBe(reply.reply);
      expect(JSON.parse(values.toolCalls)).toEqual(reply.toolCalls);
      expect(JSON.parse(values.options)).toEqual(reply.options);
      expect(scanner.completed.has('reply')).toBe(true);
    });
  }

  it('keeps what was read when the output is cut off', () => {
    const { scanner } = scanInPieces('{"reply":"I will open the', 5);
    expect(scanner.strings.reply).toBe('I will open the');
    expect(scanner.completed.has('reply')).toBe(false);
  });
});
