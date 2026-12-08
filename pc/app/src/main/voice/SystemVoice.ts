// The system voices (SpeechOutputService.swift: UtteranceSpec, chooseVoice, VoiceCache): Windows' own
// SAPI voices through the desktop helper, in place of AVSpeechSynthesizer's.
//
// Korean is spoken by the best installed ko-KR female voice (Windows: Microsoft Heami), English by the
// best en-GB female voice until Kokoro is installed (Microsoft Hazel; an en-US voice when Windows has
// no British one). The original's scoring: female +25, preferred names +6 (its Apple names and their
// Windows counterparts). The rate multiplier becomes SAPI steps (±10 is 3× faster or slower), the
// pitch multiplier SSML prosody; the samples come back whole (24 kHz) for Kyora's texture.
import { DesktopHelper } from '../platform/DesktopHelper';
import type { DetectedLanguage } from '../../shared/types';
import { Log } from '../support/log';
import type { Synth } from './SpeechOutputService';

export interface InstalledVoice { name: string; culture: string; gender: string; age: string }

const PREFERRED: Record<DetectedLanguage, string[]> = {
  // The original's (Apple) names, then Windows' British and Korean women's voices.
  en: ['Serena', 'Kate', 'Stephanie', 'Martha', 'Hazel', 'Susan', 'Libby', 'Sonia'],
  ko: ['Yuna', 'Suhyun', 'Heami', 'SunHi'],
};

/** The best voice for a language from what Windows has installed (null: none). */
export function chooseVoice(voices: InstalledVoice[], language: DetectedLanguage): InstalledVoice | null {
  const code = language === 'ko' ? 'ko-kr' : 'en-gb';
  let candidates = voices.filter((v) => v.culture.toLowerCase() === code);
  // A Windows without a British voice still has an American one; the original fell back to the default voice.
  if (!candidates.length && language === 'en') candidates = voices.filter((v) => v.culture.toLowerCase().startsWith('en'));
  if (!candidates.length) return null;
  const score = (v: InstalledVoice) => {
    let s = 10;   // SAPI has one quality tier ("default" on the iPad)
    if (v.gender === 'female') s += 25;
    if (PREFERRED[language].some((n) => v.name.includes(n))) s += 6;
    return s;
  };
  // Like Swift's max(by:), the first of equal scores wins.
  return candidates.reduce((best, v) => (score(v) > score(best) ? v : best));
}

/** SAPI rate steps for a speed multiplier (each step is 3^(1/10), about 11.6%). */
export function sapiRate(multiplier: number): number {
  return Math.max(-10, Math.min(10, Math.round((10 * Math.log(Math.max(0.1, multiplier))) / Math.log(3)))) || 0;   // never −0
}

export class SystemVoice {
  private cache: { korean: InstalledVoice | null; english: InstalledVoice | null } | null = null;
  private updated = 0;
  private refreshing?: Promise<void>;

  /** Re-reads the installed voices (at most every five minutes unless asked). */
  private async refresh(force = false) {
    if (!force && this.cache && Date.now() - this.updated < 300_000) return;
    this.refreshing ??= (async () => {
      try {
        const r = await DesktopHelper.call<{ voices: InstalledVoice[] }>('speech.voices', {}, 15_000);
        const list = r.voices ?? [];
        this.cache = { korean: chooseVoice(list, 'ko'), english: chooseVoice(list, 'en') };
        this.updated = Date.now();
        Log.voice.info(`System voices: Korean ${this.cache.korean?.name ?? 'none'}, English ${this.cache.english?.name ?? 'none'} (of ${list.length})`);
      } catch (e: any) {
        Log.voice.warn(`System voices: ${e?.message ?? e}`);
        this.cache ??= { korean: null, english: null };
      }
    })().finally(() => { this.refreshing = undefined; });
    await this.refreshing;
  }

  async voices(refresh = false): Promise<{ korean: string | null; english: string | null }> {
    if (!DesktopHelper.available) return { korean: null, english: null };
    await this.refresh(refresh);
    return { korean: this.cache?.korean?.name ?? null, english: this.cache?.english?.name ?? null };
  }

  async synthesize(text: string, language: DetectedLanguage, rate: number, pitch: number): Promise<Synth | null> {
    if (!DesktopHelper.available || !text.trim()) return null;
    await this.refresh();
    const voice = language === 'ko' ? this.cache?.korean : this.cache?.english;
    // The original gave rendering 4 s plus 0.12 s a character.
    const timeout = Math.round((4 + Array.from(text).length * 0.12) * 1000);
    const r = await DesktopHelper.call<{ sampleRate: number; pcm16: string; voice: string }>('speech.synthesize', {
      text, voice: voice?.name ?? '', rate: sapiRate(rate), pitch, sampleRate: 24_000,
    }, timeout);
    const bytes = Buffer.from(r.pcm16 ?? '', 'base64');
    if (bytes.length < 2) return null;
    const samples = new Float32Array(bytes.length >> 1);
    for (let i = 0; i < samples.length; i++) samples[i] = bytes.readInt16LE(i * 2) / 32768;
    return { samples, sampleRate: r.sampleRate || 24_000 };
  }
}
