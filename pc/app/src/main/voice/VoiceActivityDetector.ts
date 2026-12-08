// Energy-based voice-activity detector with an adaptive noise floor and hangover
// (Core/Audio/VoiceActivity.swift), ported line for line so the realtime microphone path needs no
// round trip to kyora-core. Same constants and the same IEEE double arithmetic as the Swift code;
// the tests replay a signal through both and compare every event.

export type VADEvent = { kind: 'speechStarted' } | { kind: 'speechEnded'; duration: number };

export class VoiceActivityDetector {
  /** dB above the noise floor that counts as speech. */
  marginDB = 11;
  /** Absolute minimum level for speech (dBFS). */
  minimumDB = -52;
  /** Frames of speech required to trigger a start. */
  startFrames = 3;
  /** Seconds of silence that end an utterance. */
  hangover = 0.85;
  /** Continuous "speech" longer than this is background sound (music, TV, a fan): it ends the
   *  utterance and becomes the new noise floor, so the detector can never get stuck. */
  maxSpeech = 15;

  noiseFloorDB = -60;
  isSpeaking = false;
  levelDB = -100;
  private speechRun = 0;
  private silenceTime = 0;
  private speechTime = 0;
  /** Smoothed level while speaking (used to learn sustained background sound). */
  private speechLevelDB = -100;

  /** RMS level of a block of samples in dBFS. */
  static level(samples: ArrayLike<number>): number {
    if (samples.length === 0) return -100;
    let sum = 0;
    for (let i = 0; i < samples.length; i++) { const s = samples[i]; sum += s * s; }
    const rms = Math.sqrt(sum / samples.length);
    return 20 * Math.log10(Math.max(rms, 1e-7));
  }

  /** Feed one block (its level in dBFS and duration in seconds). */
  process(db: number, duration: number): VADEvent | null {
    this.levelDB = db;
    const threshold = Math.max(this.minimumDB, this.noiseFloorDB + this.marginDB);
    const voiced = db > threshold;
    if (!this.isSpeaking) {
      // Track the noise floor only while not speaking (fast down, slow up).
      this.noiseFloorDB = db < this.noiseFloorDB ? this.noiseFloorDB * 0.7 + db * 0.3 : this.noiseFloorDB * 0.995 + db * 0.005;
      if (voiced) {
        this.speechRun += 1;
        if (this.speechRun >= this.startFrames) {
          this.isSpeaking = true;
          this.silenceTime = 0;
          this.speechTime = this.speechRun * duration;
          this.speechLevelDB = db;
          return { kind: 'speechStarted' };
        }
      } else {
        this.speechRun = 0;
      }
      return null;
    }
    this.speechTime += duration;
    this.speechLevelDB = this.speechLevelDB * 0.97 + db * 0.03;
    if (this.speechTime >= this.maxSpeech) {
      // Nobody talks for this long without a pause: treat the sound as background.
      this.isSpeaking = false;
      this.speechRun = 0;
      this.silenceTime = 0;
      this.noiseFloorDB = Math.max(this.noiseFloorDB, this.speechLevelDB - 3);
      return { kind: 'speechEnded', duration: this.speechTime };
    }
    if (voiced) {
      this.silenceTime = 0;
    } else {
      this.silenceTime += duration;
      if (this.silenceTime >= this.hangover) {
        this.isSpeaking = false;
        this.speechRun = 0;
        const d = this.speechTime - this.silenceTime;
        return { kind: 'speechEnded', duration: Math.max(0, d) };
      }
    }
    return null;
  }

  /** Normalised 0…1 level for UI meters (a Float in the original). */
  get meter(): number { return Math.fround(Math.max(0, Math.min(1, (this.levelDB + 60) / 50))); }
}

/** Hangul.hangulRatio: the share of letters that are Hangul (Core/Language/Hangul.swift). */
export function hangulRatio(text: string): number {
  let hangul = 0, letters = 0;
  for (const ch of text) {
    const v = ch.codePointAt(0)!;
    const isHangul = (v >= 0xac00 && v <= 0xd7a3) || (v >= 0x3131 && v <= 0x318e) || (v >= 0x1100 && v <= 0x11ff);
    if (isHangul) { hangul += 1; letters += 1; } else if (/\p{Alphabetic}/u.test(ch)) letters += 1;
  }
  return letters === 0 ? 0 : hangul / letters;
}
