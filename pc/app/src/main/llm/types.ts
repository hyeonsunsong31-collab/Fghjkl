// The language-engine contract of the original (LLM/LanguageEngine.swift).
import type { DetectedLanguage } from '../../shared/types';
import type { GatedChannel } from '../core/CoreAPI';

/** A request to a language model, already shaped by the neural core (thalamic context gating,
 *  cerebellar generation parameters). */
export interface LLMRequest {
  userText: string;
  language: DetectedLanguage;
  context: GatedChannel[];
  withTools: boolean;
  temperature: number;
  maxTokens: number;
  verbosity: number;
  /** Extra correction instruction from the output controller (on retries). */
  correction?: string | null;
  /** Pictures for the vision model (camera frame, shared screen, attached photos) as data URLs. */
  images?: string[];
}

export interface ToolCallRecord { name: string; arguments: string; result: string; success: boolean; duration: number }

export interface LLMResult {
  reply: string;
  errorExplanation: string;
  processExplanation: string;
  options: string[];
  recommendation: string;
  toolCalls: ToolCallRecord[];
  engineName: string;
}

export function llmResult(reply: string, engineName: string, extra: Partial<LLMResult> = {}): LLMResult {
  return { reply, errorExplanation: '', processExplanation: '', options: [], recommendation: '', toolCalls: [], engineName, ...extra };
}

export const toolsSucceeded = (r: LLMResult) => r.toolCalls.some((c) => c.success);

/** Common interface of Kyora's language engines. */
export interface LanguageEngine {
  readonly name: string;
  readonly isAvailable: boolean;
  readonly unavailableReason: string | null;
  prewarm(): void;
  /** Generate a reply; `onText` receives incremental reply text for streaming speech. */
  respond(request: LLMRequest, onText: (delta: string) => void, signal?: AbortSignal): Promise<LLMResult>;
}

/** Builds the prompt text shared by all engines (PromptBuilder in the original). */
export function buildPrompt(request: LLMRequest): string {
  const parts: string[] = [];
  const ko = request.language === 'ko';
  if (request.context.length) {
    const header = ko ? '참고 맥락:' : 'Context:';
    parts.push(header + '\n' + request.context.map((c) => `- [${c.kind}] ${c.text}`).join('\n'));
  }
  let lengthHint: string;
  if (request.verbosity < 0.3) lengthHint = ko ? '한두 문장으로 아주 간결하게 답하십시오.' : 'Answer in one or two short sentences.';
  else if (request.verbosity < 0.7) lengthHint = ko ? '간결하게 답하십시오.' : 'Be concise.';
  else lengthHint = ko ? '충분히 자세히 답하십시오.' : 'You may answer in some detail.';
  parts.push(lengthHint);
  if (request.correction) parts.push(request.correction);
  const label = ko ? '사용자:' : 'User:';
  parts.push(`${label} ${request.userText}`);
  return parts.join('\n\n');
}

export class DeadlineError extends Error {
  constructor(readonly seconds: number) { super(`timed out after ${Math.round(seconds)} s`); }
}

/** Runs `body` with an abort signal that fires after `seconds` (or when `outer` aborts). */
export async function withDeadline<T>(seconds: number, body: (signal: AbortSignal) => Promise<T>, outer?: AbortSignal): Promise<T> {
  const controller = new AbortController();
  const onOuter = () => controller.abort(outer?.reason);
  outer?.addEventListener('abort', onOuter, { once: true });
  let timer: NodeJS.Timeout | undefined;
  try {
    return await Promise.race([
      body(controller.signal),
      new Promise<T>((_, reject) => { timer = setTimeout(() => { controller.abort(new DeadlineError(seconds)); reject(new DeadlineError(seconds)); }, seconds * 1000); }),
    ]);
  } finally {
    clearTimeout(timer);
    outer?.removeEventListener('abort', onOuter);
  }
}
