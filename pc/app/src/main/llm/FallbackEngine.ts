// Used when no language model is available. It still executes every built-in command (via the
// grammar) and answers from memory, and explains clearly how to enable a full language model.
import { llmResult, type LanguageEngine, type LLMRequest, type LLMResult } from './types';

export class FallbackEngine implements LanguageEngine {
  readonly name = 'Built-in responses';
  readonly isAvailable = true;
  readonly unavailableReason = null;
  /** brain.recall(text, k: 1) */
  recall?: (text: string) => Promise<{ text: string; score: number } | null>;

  prewarm() {}

  async respond(request: LLMRequest, onText: (delta: string) => void): Promise<LLMResult> {
    const ko = request.language === 'ko';
    const text = request.userText.toLowerCase();
    let reply: string;
    const memory = await this.recall?.(request.userText).catch(() => null);
    if (['hello', 'hi', 'good morning', 'good evening', '안녕', '반가워'].some((w) => text.includes(w))) {
      reply = ko ? '안녕하십니까. 무엇을 도와드릴까요?' : 'Good day, sir. How may I help?';
    } else if (['thank', '고마', '감사'].some((w) => text.includes(w))) {
      reply = ko ? '천만의 말씀입니다.' : "You're most welcome, sir.";
    } else if (memory && memory.score > 0.35) {
      reply = ko ? `기억하기로는 이렇습니다. ${memory.text}` : `From memory, sir: ${memory.text}`;
    } else {
      reply = ko
        ? '그 질문에 답하려면 언어 모델이 필요합니다. 설정에서 언어 모델 상태를 확인하시거나 모델을 다시 내려받아 주십시오. 기본 명령은 지금도 모두 실행할 수 있습니다.'
        : 'To answer that properly I need the language model, sir. Please check its status in Settings or download the model again. All built-in commands work in the meantime.';
    }
    onText(reply);
    return llmResult(reply, this.name, { options: ko ? ['도움말', '설정 열어'] : ['help', 'open settings'] });
  }
}
