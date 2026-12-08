// The PC's on-device language engine: Qwen3.5 in llama-server, used exactly where the iPad used
// Apple Intelligence (AppleFMEngine.swift). Same persona instructions, same eight tools, the same
// structured reply (GeneratedReply) streamed so speech starts on the first words, the same thalamic
// fallback (halve the admitted context once when the context window is exceeded).
import type { DetectedLanguage } from '../../shared/types';
import { buildPrompt, llmResult, type LanguageEngine, type LLMRequest, type LLMResult, type ToolCallRecord } from './types';
import { JsonStreamScanner } from './jsonStream';
import { replyInstructions, replySchema, toolsFor, type ToolSpec } from './schemas';
import { LlamaServer, LlamaServerError } from './LlamaServer';
import { Log } from '../support/log';

/** Sampling of the original on-device Qwen runtime (top-k 40, top-p 0.9, repeat penalty 1.08 over 64 tokens). */
export const SAMPLING = { top_k: 40, top_p: 0.9, repeat_penalty: 1.08, repeat_last_n: 64 };

/** Records tool calls made by the language model during one turn (ToolCallLog). */
export class ToolCallLog {
  calls: ToolCallRecord[] = [];
  reset() { this.calls = []; }
  append(call: ToolCallRecord) { this.calls.push(call); }
}

export type ToolInvoker = (name: string, args: Record<string, string>) => Promise<string>;

export interface EngineDeps {
  server: LlamaServer;
  instructions: (language: DetectedLanguage) => Promise<string>;
  invokeTool: ToolInvoker;
  toolLog: ToolCallLog;
  /** Extra tokens for the JSON structure around the reply (field names, explanations, options). */
  structureTokens?: number;
}

/** Maximum tool rounds before the model must answer. */
const MAX_TOOL_ROUNDS = 3;

export class LocalLLMEngine implements LanguageEngine {
  readonly name = 'Qwen3.5 (local, llama.cpp)';
  constructor(private readonly deps: EngineDeps) {}

  get isAvailable(): boolean { return this.deps.server.ready; }
  get unavailableReason(): string | null { return this.isAvailable ? null : `The local language model is ${this.deps.server.status}.`; }

  /** The server keeps the persona prompt cached (cache_prompt); nothing else to warm. */
  prewarm() { /* llama-server keeps the model loaded and the system prompt cached */ }

  async respond(request: LLMRequest, onText: (delta: string) => void, signal?: AbortSignal): Promise<LLMResult> {
    this.deps.toolLog.reset();
    let context = request.context;
    let attempt = 0;
    for (;;) {
      attempt++;
      try {
        return await this.run({ ...request, context }, onText, signal);
      } catch (e) {
        if (e instanceof LlamaServerError && e.contextOverflow && attempt === 1 && context.length) {
          // Thalamic fallback: halve the admitted context and retry.
          context = context.slice(0, Math.floor(context.length / 2));
          Log.llm.warn('context window exceeded: retrying with half the context');
          continue;
        }
        throw e;
      }
    }
  }

  private async run(request: LLMRequest, onText: (delta: string) => void, signal?: AbortSignal): Promise<LLMResult> {
    const tools = toolsFor(request.withTools);
    const persona = await this.deps.instructions(request.language);
    // Pictures go to the model only when it can read them (a model without its vision projector
    // would refuse the whole request).
    const images = this.deps.server.canSee ? request.images ?? [] : [];
    const userContent: any = images.length
      ? [{ type: 'text', text: buildPrompt(request) }, ...images.map((url) => ({ type: 'image_url', image_url: { url } }))]
      : buildPrompt(request);
    const messages: any[] = [{ role: 'user', content: userContent }];
    let lastFields: Record<string, unknown> = {};
    for (let round = 0; round <= MAX_TOOL_ROUNDS; round++) {
      const allowTools: ToolSpec[] | null = round < MAX_TOOL_ROUNDS ? tools : null;
      const system = `${persona}\n\n${replyInstructions(allowTools)}`;
      const scanner = new JsonStreamScanner();
      let pendingCalls: { name: string; arguments: Record<string, unknown> }[] | null = null;
      const local = new AbortController();
      const abortLocal = () => local.abort(signal?.reason);
      signal?.addEventListener('abort', abortLocal, { once: true });
      scanner.onString = (key, delta) => { if (key === 'reply') onText(delta); };
      scanner.onValue = (key, raw) => {
        if (key !== 'toolCalls') return;
        try {
          const calls = JSON.parse(raw);
          if (Array.isArray(calls) && calls.length) { pendingCalls = calls; local.abort('tool calls ready'); }
        } catch { /* keep generating */ }
      };
      const body = {
        messages: [{ role: 'system', content: system }, ...messages],
        temperature: request.temperature,
        max_tokens: request.maxTokens + (this.deps.structureTokens ?? 160),
        ...SAMPLING,
        response_format: { type: 'json_schema', json_schema: { name: 'GeneratedReply', strict: true, schema: replySchema(allowTools) } },
        chat_template_kwargs: { enable_thinking: false },
        cache_prompt: true,
      };
      try {
        for await (const chunk of this.deps.server.chatStream(body, local.signal)) {
          const delta = chunk.choices?.[0]?.delta?.content;
          if (delta) scanner.feed(delta);
        }
      } catch (e: any) {
        if (!(pendingCalls && local.signal.aborted && !signal?.aborted)) throw e;
      } finally {
        signal?.removeEventListener('abort', abortLocal);
      }
      if (signal?.aborted) throw signal.reason instanceof Error ? signal.reason : new Error('cancelled');
      const calls = pendingCalls as { name: string; arguments: Record<string, unknown> }[] | null;
      if (calls && calls.length) {
        // Run the tools, give the model their results, and let it continue.
        const results: string[] = [];
        for (const call of calls) {
          const args: Record<string, string> = {};
          for (const [k, v] of Object.entries(call.arguments ?? {})) args[k] = typeof v === 'string' ? v : String(v);
          const result = await this.deps.invokeTool(call.name, args);
          results.push(`${call.name}(${Object.entries(args).map(([k, v]) => `${k}: ${JSON.stringify(v)}`).join(', ')}) → ${result}`);
          if (signal?.aborted) throw new Error('cancelled');
        }
        messages.push({ role: 'assistant', content: scanner.text.trim() + (scanner.text.trim().endsWith(']') ? '}' : '') });
        messages.push({ role: 'user', content: `${request.language === 'ko' ? '도구 결과' : 'Tool results'}:\n${results.join('\n')}` });
        continue;
      }
      lastFields = scanner.result();
      break;
    }
    const str = (v: unknown) => (typeof v === 'string' ? v : '');
    const options = Array.isArray(lastFields.options) ? (lastFields.options as unknown[]).filter((o): o is string => typeof o === 'string' && o.length > 0) : [];
    return llmResult(str(lastFields.reply), this.name, {
      errorExplanation: str(lastFields.errorExplanation),
      processExplanation: str(lastFields.processExplanation),
      options,
      recommendation: str(lastFields.recommendation),
      toolCalls: [...this.deps.toolLog.calls],
    });
  }
}

/**
 * Structured generation for the 3D designer and the coding agent (GeneratedModelSpec,
 * GeneratedCodePlan): one JSON object, no tools.
 */
export async function generateStructured<T>(server: LlamaServer, opts: {
  instructions: string; prompt: string; schemaName: string; schema: object; temperature: number; maxTokens: number; signal?: AbortSignal;
}): Promise<T> {
  const scanner = new JsonStreamScanner();
  for await (const chunk of server.chatStream({
    messages: [{ role: 'system', content: opts.instructions }, { role: 'user', content: opts.prompt }],
    temperature: opts.temperature,
    max_tokens: opts.maxTokens,
    ...SAMPLING,
    response_format: { type: 'json_schema', json_schema: { name: opts.schemaName, strict: true, schema: opts.schema } },
    chat_template_kwargs: { enable_thinking: false },
    cache_prompt: true,
  }, opts.signal)) {
    const delta = chunk.choices?.[0]?.delta?.content;
    if (delta) scanner.feed(delta);
  }
  return scanner.result() as T;
}
