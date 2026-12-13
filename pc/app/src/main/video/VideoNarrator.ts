// The spoken lines of a video (Video/VideoNarrator.swift), recorded on the PC: the neural British voice
// for English when it is installed, otherwise the best voice of the language (Korean: the Korean
// neural voice, else Microsoft Heami). Nothing is played. The core resamples each line to the
// soundtrack's rate, ducks the music under it and mixes it in.
import type { DetectedLanguage } from '../../shared/types';
import type { Synth } from '../voice/SpeechOutputService';

export interface NarrationLine { start: number; samples: Float32Array; sampleRate: number }
export interface TimedText { start: number; end: number; text: string }
export type Narrate = (text: string, language: DetectedLanguage) => Promise<Synth | null>;

export async function recordNarration(lines: TimedText[], korean: boolean, narrate: Narrate, cancelled: () => boolean): Promise<NarrationLine[]> {
  const out: NarrationLine[] = [];
  for (const line of lines) {
    const text = line.text.trim();
    if (!text) continue;
    if (cancelled()) break;
    const voice = await narrate(text, korean ? 'ko' : 'en').catch(() => null);
    if (!voice || !voice.samples.length || voice.sampleRate <= 0) continue;
    out.push({ start: line.start, samples: voice.samples, sampleRate: voice.sampleRate });
  }
  return out;
}
