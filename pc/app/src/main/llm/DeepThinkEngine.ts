// **Deep Think**: the same local model with thinking switched on (the iPad loaded a separate Qwen3
// runtime for this; here the loaded Qwen3.5 thinks without reloading). As in the original, device
// functions are called with <tool_call>{"name": "run_command", …}</tool_call> in the text, and the
// thinking and tool markup are hidden from the chat and the voice by the ThinkFilter.
import type { DetectedLanguage } from '../../shared/types';
import { buildPrompt, llmResult, type LanguageEngine, type LLMRequest, type LLMResult, type ToolCallRecord } from './types';
import { ThinkFilter, stripMarkup, toolCalls } from './chatTemplate';
import { SAMPLING, type ToolInvoker } from './LocalLLMEngine';
import type { LlamaServer } from './LlamaServer';

export interface DeepThinkDeps {
  server: LlamaServer;
  instructions: (language: DetectedLanguage) => Promise<string>;
  invokeTool: ToolInvoker;
  /** Thinking budget in tokens (AC power: 2,048; battery: 512). */
  thinkingBudget: () => number;
  /** Deep Think is switched on in settings (the model itself is always the loaded one). */
  enabled: () => boolean;
}

export class DeepThinkEngine implements LanguageEngine {
  readonly name = 'Deep Think (local Qwen3.5, thinking)';
  constructor(private readonly deps: DeepThinkDeps) {}

  /** A language model is installed (Deep Think is the same model, thinking). */
  get installed(): boolean { return this.deps.server.currentConfig !== undefined; }
  get isAvailable(): boolean { return this.deps.server.ready && this.deps.enabled(); }
  get unavailableReason(): string | null { return this.isAvailable ? null : this.statusText; }
  get statusText(): string {
    if (!this.deps.server.ready) return `Not ready (${this.deps.server.status})`;
    return this.deps.enabled() ? 'Ready — same model, thinking on' : 'Off';
  }
  prewarm() {}

  async respond(request: LLMRequest, onText: (delta: string) => void, signal?: AbortSignal): Promise<LLMResult> {
    const ko = request.language === 'ko';
    const system = (await this.deps.instructions(request.language)) + (ko
      ? ' 기기 기능이 필요하면 <tool_call>{"name": "run_command", "arguments": {"command": "..."}}</tool_call> 형식으로 호출하십시오.'
      : ' To use a device function, emit <tool_call>{"name": "run_command", "arguments": {"command": "..."}}</tool_call>.');
    const filter = new ThinkFilter();
    let raw = '';
    let visible = '';
    for await (const chunk of this.deps.server.chatStream({
      messages: [{ role: 'system', content: system }, { role: 'user', content: buildPrompt(request) }],
      temperature: request.temperature,
      max_tokens: request.maxTokens + this.deps.thinkingBudget(),
      ...SAMPLING,
      chat_template_kwargs: { enable_thinking: true },
      cache_prompt: true,
    }, signal)) {
      const piece: string | undefined = chunk.choices?.[0]?.delta?.content;
      if (!piece) continue;
      raw += piece;
      const shown = filter.feed(piece);
      if (shown) { visible += shown; onText(shown); }
    }
    const calls: ToolCallRecord[] = [];
    for (const call of toolCalls(raw)) {
      if (call.name !== 'run_command') continue;
      const started = Date.now();
      const result = await this.deps.invokeTool('run_command', { command: call.arguments.command ?? '' });
      calls.push({ name: call.name, arguments: JSON.stringify(call.arguments), result, success: !result.startsWith('FAILED'), duration: (Date.now() - started) / 1000 });
    }
    return llmResult(stripMarkup(visible), this.name, { toolCalls: calls });
  }
}
