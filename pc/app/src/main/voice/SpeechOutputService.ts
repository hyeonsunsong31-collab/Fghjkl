// Speaks Kyora's replies (Voice/SpeechOutputService.swift).
//
// - English: Kokoro-82M, a British woman's neural voice (Emma by default); until the model is
//   installed, the best installed en-GB female system voice.
// - Korean: the Korean neural voice when installed, otherwise the best ko-KR female system voice
//   (Windows: Microsoft Heami), formal register.
// - Every spoken sentence gets Kyora's texture (Core VoiceFX ".kyora"): a light metallic shimmer
//   and a soft echo, so the voice sounds synthetic while every word stays clear.
//
// Sentence by sentence, so speech starts while the language model is still generating, and it can
// be cut off instantly (barge-in). Audio plays in the HUD's WebAudio (AudioOut).
import type { DetectedLanguage } from '../../shared/types';
import { CrashLog } from '../support/CrashLog';
import { Log } from '../support/log';

export interface Synth { samples: Float32Array; sampleRate: number }

/** Where the samples are played (the HUD renderer's audio engine). */
export interface AudioOut {
  play(samples: Float32Array, sampleRate: number, generation: number): void;
  stop(): void;
  readonly isPlaying: boolean;
  onDrained?: () => void;
}

export interface SpeechEngines {
  /** Kokoro (English neural voice): 24 kHz samples, post-processed like the original. */
  kokoro?: { readonly ready: boolean; synthesize(text: string, voice: string, speed: number): Promise<Float32Array> };
  /** Korean neural voice (optional). */
  korean?: { readonly ready: boolean; readonly name: string; synthesize(text: string, rate: number): Promise<Synth> };
  /** The system voice (Windows SAPI through the desktop helper). */
  system?: {
    synthesize(text: string, language: DetectedLanguage, rate: number, pitch: number): Promise<Synth | null>;
    /** The installed voice each language would use (null: none installed); `refresh` re-reads them. */
    voices(refresh?: boolean): Promise<{ korean: string | null; english: string | null }>;
  };
  /** Kyora's texture (Core VoiceFX). */
  texture(samples: Float32Array, sampleRate: number): Promise<Float32Array>;
}

const ENDS = '.!?。…\n';

export class SpeechOutputService {
  muted = false;
  englishVoice = 'bf_emma';
  /** Multiplier from the cerebellum / user preference. */
  rate = 1;
  kokoroReady = false;
  private speaking = false;
  private lastSpeechEnd = 0;
  onSpeakingChanged?: (speaking: boolean) => void;
  /** Text currently being spoken (used to reject our own echo during barge-in detection). */
  currentText = '';
  /** Sentences spoken recently (for rejecting our own voice picked up by the microphone). */
  private spokenHistory: { text: string; time: number }[] = [];
  private queue: { text: string; language: DetectedLanguage }[] = [];
  private pumping = false;
  private generation = 0;
  private streamBuffer = '';

  constructor(private readonly engines: SpeechEngines, private readonly out: AudioOut) {
    out.onDrained = () => { if (!this.queue.length && !this.pumping) { this.setSpeaking(false); this.currentText = ''; } };
  }

  get isSpeaking() { return this.speaking; }
  private setSpeaking(on: boolean) {
    const old = this.speaking;
    this.speaking = on;
    if (old && !on) this.lastSpeechEnd = Date.now();
    if (old !== on) this.onSpeakingChanged?.(on);
  }

  setKokoroReady(ready: boolean) { this.kokoroReady = ready; }

  // Public API -------------------------------------------------------------------------------------

  /** Speak a complete text. */
  speak(text: string, language: DetectedLanguage) {
    const clean = text.trim();
    if (!clean) return;
    for (const s of SpeechOutputService.sentences(clean)) this.queue.push({ text: s, language });
    this.pump();
  }

  /** Streaming: append newly generated text; complete sentences are spoken immediately. */
  appendStream(delta: string, language: DetectedLanguage) {
    this.streamBuffer += delta;
    const sentences = SpeechOutputService.sentences(this.streamBuffer);
    const ends = SpeechOutputService.endsSentence(this.streamBuffer);
    if (!(sentences.length > 1 || ends)) return;
    const tail = ends ? '' : (sentences.pop() ?? '');
    for (const s of sentences) this.queue.push({ text: s, language });
    this.streamBuffer = tail;
    this.pump();
  }

  finishStream(language: DetectedLanguage) {
    const rest = this.streamBuffer.trim();
    this.streamBuffer = '';
    if (rest) this.queue.push({ text: rest, language });
    this.pump();
  }

  /** Stop immediately and discard everything queued. */
  stop() {
    this.generation++;
    this.queue = [];
    this.streamBuffer = '';
    this.out.stop();
    this.pumping = false;
    this.setSpeaking(false);
    this.currentText = '';
  }

  /** Seconds since Kyora last stopped speaking (very large if it never spoke). */
  get secondsSinceSpeechEnded(): number { return this.speaking ? 0 : (Date.now() - this.lastSpeechEnd) / 1000; }

  /** What Kyora said in the last `seconds`, including the sentence it is saying now (for the voice gate). */
  recentSpokenText(seconds = 8): string {
    const now = Date.now();
    return [...this.spokenHistory.filter((h) => now - h.time < seconds * 1000).map((h) => h.text), this.currentText].join(' ');
  }

  /** Sentences of the last `seconds` (the voice gate's `spokenRecently`). */
  recentSentences(seconds = 8): string[] {
    const now = Date.now();
    const list = this.spokenHistory.filter((h) => now - h.time < seconds * 1000).map((h) => h.text);
    if (this.currentText && !list.includes(this.currentText)) list.push(this.currentText);
    return list;
  }

  // Pipeline ---------------------------------------------------------------------------------------

  private pump() {
    if (this.pumping || !this.queue.length) return;
    if (this.muted) { this.queue = []; return; }
    this.pumping = true;
    this.setSpeaking(true);
    const gen = this.generation;
    void (async () => {
      while (gen === this.generation && this.queue.length) {
        const item = this.queue.shift()!;
        this.currentText = item.text;
        this.spokenHistory.push({ text: item.text, time: Date.now() });
        if (this.spokenHistory.length > 12) this.spokenHistory.splice(0, this.spokenHistory.length - 12);
        try {
          const synth = await this.synthesize(item.text, item.language);
          if (gen !== this.generation) break;
          if (synth && synth.samples.length) {
            const textured = await this.engines.texture(synth.samples, synth.sampleRate);
            if (gen !== this.generation) break;
            this.out.play(textured, synth.sampleRate, gen);
          }
        } catch (e: any) {
          Log.voice.error(`Speech synthesis failed: ${e?.message ?? e}`);
        }
      }
      if (gen === this.generation) {
        this.pumping = false;
        if (!this.out.isPlaying && !this.queue.length) this.setSpeaking(false);
      }
    })();
  }

  private async synthesize(text: string, language: DetectedLanguage): Promise<Synth | null> {
    const e = this.engines;
    if (language === 'en' && this.kokoroReady && e.kokoro?.ready) {
      CrashLog.breadcrumb('speech: Kokoro synthesis');
      const samples = await e.kokoro.synthesize(text, this.englishVoice, this.rate).catch(() => new Float32Array(0));
      if (samples.length) return { samples, sampleRate: 24_000 };
    }
    if (language === 'ko' && e.korean?.ready) {
      CrashLog.breadcrumb('speech: Korean neural voice');
      const s = await e.korean.synthesize(text, this.rate).catch(() => null);
      if (s?.samples.length) return s;
    }
    CrashLog.breadcrumb('speech: system voice render');
    // The original's system-voice settings: rate × (Korean 1.0, English 0.96), pitch 0.92 / 0.9.
    const rate = (language === 'ko' ? 1.0 : 0.96) * this.rate;
    const pitch = language === 'ko' ? 0.92 : 0.9;
    return (await e.system?.synthesize(text, language, rate, pitch).catch(() => null)) ?? null;
  }

  /**
   * A video's narration (Video/VideoNarrator.swift): the neural British voice for English when it is
   * installed (Emma, a little slower), otherwise the best voice of the language at 0.96 of the normal
   * rate. Nothing is played, and no texture is added (the narrator is not Kyora speaking).
   */
  async narrate(text: string, language: DetectedLanguage): Promise<Synth | null> {
    const e = this.engines;
    if (language === 'en' && this.kokoroReady && e.kokoro?.ready) {
      const samples = await e.kokoro.synthesize(text, 'bf_emma', 0.95).catch(() => new Float32Array(0));
      if (samples.length) return { samples, sampleRate: 24_000 };
    }
    if (language === 'ko' && e.korean?.ready) {
      const s = await e.korean.synthesize(text, 0.96).catch(() => null);
      if (s?.samples.length) return s;
    }
    return (await e.system?.synthesize(text, language, 0.96, 1).catch(() => null)) ?? null;
  }

  /** The voice each language is spoken with now (SelfCheck; VoiceCache in the original). */
  async voiceStatus(refresh = false): Promise<{ korean: string | null; english: string | null }> {
    const system = (await this.engines.system?.voices(refresh).catch(() => null)) ?? { korean: null, english: null };
    return {
      korean: this.engines.korean?.ready ? this.engines.korean.name : system.korean,
      english: this.kokoroReady && this.engines.kokoro?.ready ? `Kokoro ${this.englishVoice}` : system.english,
    };
  }

  // Sentence segmentation ---------------------------------------------------------------------------

  static endsSentence(s: string): boolean {
    const t = s.replace(/[\t\p{Zs}]+$/u, '');
    const last = t[t.length - 1];
    return last !== undefined && ENDS.includes(last);
  }

  static sentences(text: string): string[] {
    const out: string[] = [];
    let current = '';
    const chars = Array.from(text);
    for (let i = 0; i < chars.length; i++) {
      const ch = chars[i];
      current += ch;
      if (ENDS.includes(ch)) {
        const next = i + 1 < chars.length ? chars[i + 1] : ' ';
        if (ch === '.' && /\p{N}/u.test(next)) continue;
        const s = current.trim();
        if (Array.from(s).length >= 2) { out.push(s); current = ''; }
      }
    }
    const tail = current.trim();
    if (tail) out.push(tail);
    return out;
  }
}
