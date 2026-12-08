// Core/LM/ChatTemplate.swift's behaviour (the original LMTests.testChatTemplateAndThinkFilter).
import { describe, expect, it } from 'vitest';
import { ThinkFilter, stripMarkup, toolCalls } from '../src/main/llm/chatTemplate';

describe('chat template', () => {
  it('hides thinking and tool calls from the stream, as the original test expects', () => {
    const f = new ThinkFilter();
    let shown = '';
    for (const piece of ['Hello <thi', 'nk>secret plan</th', 'ink> sir. <tool_call>{"name":"run_command",', '"arguments":{"command":"open 3D"}}</tool_call> Done.']) {
      shown += f.feed(piece);
    }
    expect(shown).toBe('Hello  sir.  Done.');
  });

  it('parses tool calls and strips markup', () => {
    expect(toolCalls('x <tool_call>{"name":"run_command","arguments":{"command":"open 3D"}}</tool_call>'))
      .toEqual([{ name: 'run_command', arguments: { command: 'open 3D' } }]);
    expect(stripMarkup('<think>a</think>Yes, sir.<|im_end|>')).toBe('Yes, sir.');
  });

  it('never shows an end-of-turn token', () => {
    const f = new ThinkFilter();
    expect(f.feed('Done.<|im_end|>') + f.feed('')).not.toContain('<|im_end|>');
  });
});
