// Decides, for each sentence heard while Kyora is awake, whether it was meant for Kyora or for
// someone else (Core AddresseeDetector), and learns from the user: the voice that talks to Kyora,
// and corrections ("I was talking to you" / "너한테 한 말 아니야"). (Voice/AddresseeService.swift)
//
// PC: "on a call" = another app is using the microphone right now (Windows privacy ConsentStore);
// "media playing" = Kyora's own music; contact names come from Kyora's own contacts.
import type { CoreAPI, AddresseeContext } from '../core/CoreAPI';
import type { RecordKeeper } from '../memory/RecordKeeper';
import type { AddresseeMode, DetectedLanguage } from '../../shared/types';
import { Defaults } from '../support/Defaults';
import { InputDiagnostics } from '../support/InputDiagnostics';

export type { VoiceFeatures } from '../core/CoreAPI';
import type { VoiceFeatures } from '../core/CoreAPI';
export interface AddresseeVerdict { directed: boolean; probability: number; cues: string[]; features: Record<string, number>; otherAddressee?: string | null; namedJarvis: boolean }
export interface Heard { text: string; language: DetectedLanguage; features: Record<string, number>; voice: VoiceFeatures | null; at: number }
export type Attention = 'unknown' | 'lookingAtScreen' | 'lookingAway' | 'noFace';

interface VoiceProfileState { count: number; mean: number[]; spread: number[] }

export class AddresseeService {
  static readonly attentionKey = 'JarvisAttention';
  private detector = '';
  private profile = '';
  private profileState: VoiceProfileState = { count: 0, mean: [], spread: [] };
  private profileReady = false;
  private detectorMode: AddresseeMode = 'smart';
  corrections = 0;
  lastIgnored: Heard | null = null;
  lastAccepted: Heard | null = null;
  lastVerdict: AddresseeVerdict | null = null;
  private latestVoice: { features: VoiceFeatures; at: number } | null = null;
  private previousVoice: { features: VoiceFeatures; at: number } | null = null;
  private otherVoiceUntil = 0;
  private forOthers: number[] = [];
  private pendingEnrollment: { why: string; at: number } | null = null;
  knownNames: string[] = [];
  /** Is another app using the microphone (a call)? Supplied by the desktop helper. */
  onCall: () => boolean = () => false;
  /** The camera cue (looking at the screen), when enabled (vision milestone). */
  attention: { running: boolean; start(): Promise<boolean>; stop(): void; attention(from: number, to: number): Attention } | null = null;

  constructor(private readonly core: CoreAPI, private readonly records: RecordKeeper) {}

  async load() {
    let saved: unknown = null;
    try { saved = JSON.parse(this.records.setting('addressee') ?? 'null'); } catch { saved = null; }
    let profile: unknown = null;
    try { profile = JSON.parse(this.records.setting('voiceProfile') ?? 'null'); } catch { profile = null; }
    // CI and tests: start from the default model every launch.
    if (process.env.KYORA_RESET_ADDRESSEE === '1') { saved = null; profile = null; }
    const mode = Defaults.string('JarvisAddresseeMode') as AddresseeMode | null;
    const d = await this.core.call<{ h: string }>('addressee.create', { state: saved ?? undefined, mode: mode ?? undefined })
      .catch(() => this.core.call<{ h: string }>('addressee.create', { mode: mode ?? undefined }));
    this.detector = d.h;
    const p = await this.core.call<{ h: string }>('voiceProfile.create', { state: profile ?? undefined })
      .catch(() => this.core.call<{ h: string }>('voiceProfile.create', {}));
    this.profile = p.h;
    await this.refreshState();
  }

  private async refreshState() {
    const state = await this.core.call<any>('addressee.state', { h: this.detector });
    this.detectorMode = state.mode ?? 'smart';
    this.corrections = state.corrections ?? 0;
    const info = await this.core.call<{ profile: VoiceProfileState; isReady: boolean }>('voiceProfile.state', { h: this.profile });
    this.profileState = info.profile;
    this.profileReady = info.isReady;
  }

  get mode(): AddresseeMode { return this.detectorMode; }
  async setMode(mode: AddresseeMode) {
    const state = await this.core.call<any>('addressee.setMode', { h: this.detector, mode });
    this.detectorMode = mode;
    this.save(state);
    InputDiagnostics.note('Addressee mode: ' + mode);
  }

  /** The optional camera cue ("look at me"). */
  get attentionEnabled(): boolean { return Defaults.bool(AddresseeService.attentionKey); }
  set attentionEnabled(on: boolean) { Defaults.set(AddresseeService.attentionKey, on); }

  get voiceSummary(): string {
    const p = this.profileState;
    if (this.profileReady) {
      const pitch = Math.trunc(p.mean.length > 12 ? 100 * Math.pow(2, p.mean[12] / 12) : 0);
      return `learned from ${p.count} utterances (pitch ≈ ${pitch} Hz)`;
    }
    return `learning (${p.count} of 3 utterances)`;
  }

  // Voice -----------------------------------------------------------------------------------------

  /** The voice of an utterance that just ended. Kyora's own voice (heard while it speaks) is skipped. */
  async noteVoice(features: VoiceFeatures, jarvisSpeaking: boolean) {
    if (jarvisSpeaking) return;
    const now = Date.now();
    this.previousVoice = this.latestVoice;
    this.latestVoice = { features, at: now };
    const pending = this.pendingEnrollment;
    if (pending && now - pending.at < 6000) {
      this.pendingEnrollment = null;
      await this.enroll(features, pending.why);
      return;
    }
    const similarity = (await this.core.call<{ value: number | null }>('voiceProfile.similarity', { h: this.profile, features })).value;
    if (similarity != null && similarity < 0.25) {
      this.otherVoiceUntil = now + 30_000;
      InputDiagnostics.note(`Voice: another voice (similarity ${similarity.toFixed(2)})`);
    } else if (this.previousVoice && now - this.previousVoice.at < 20_000
      && (await this.core.call<{ value: boolean }>('voiceProfile.differentSpeakers', { h: this.profile, a: this.previousVoice.features, b: features })).value) {
      this.otherVoiceUntil = now + 30_000;
      InputDiagnostics.note('Voice: two different voices in a row');
    }
  }

  /** The voice of the utterance just recognised (it ended a moment before the words arrived). */
  private get currentVoice(): VoiceFeatures | null {
    const v = this.latestVoice;
    return v && Date.now() - v.at < 6000 ? v.features : null;
  }

  /** Learn the user's voice from speech surely theirs (the wake phrase, their name for Kyora,
   *  push-to-talk, a correction): the utterance that just ended, or the next one to arrive. */
  enrollCurrentVoice(why: string) {
    const v = this.latestVoice;
    if (v && Date.now() - v.at < 2500) void this.enroll(v.features, why);
    else this.pendingEnrollment = { why, at: Date.now() };
  }

  private async enroll(voice: VoiceFeatures, why: string) {
    const info = await this.core.call<{ profile: VoiceProfileState; isReady: boolean }>('voiceProfile.add', { h: this.profile, features: voice });
    this.profileState = info.profile;
    this.profileReady = info.isReady;
    this.records.setSetting('voiceProfile', JSON.stringify(info.profile));
    if (info.profile.count <= 3 || info.profile.count % 10 === 0) InputDiagnostics.note(`Voice profile: ${info.profile.count} utterances (${why})`);
  }

  // Judging ---------------------------------------------------------------------------------------

  async judge(text: string, base: AddresseeContext & { mediaPlaying?: boolean }, start: number | null, end: number | null): Promise<AddresseeVerdict> {
    const voice = this.currentVoice;
    const now = Date.now();
    const voiceMatch = voice ? (await this.core.call<{ value: number | null }>('voiceProfile.similarity', { h: this.profile, features: voice })).value : null;
    this.forOthers = this.forOthers.filter((t) => now - t <= 30_000);
    const context: Record<string, unknown> = {
      ...base,
      voiceMatch,
      otherVoiceRecently: now < this.otherVoiceUntil,
      recentlyForOthers: this.forOthers.length,
      onCall: this.onCall(),
      mediaPlaying: base.mediaPlaying ?? false,
      knownNames: this.knownNames,
    };
    if (this.attention?.running) context.attention = this.attention.attention(start ?? now - 3000, end ?? now);
    const verdict = await this.core.call<AddresseeVerdict>('addressee.judge', { h: this.detector, text, context });
    this.lastVerdict = verdict;
    return verdict;
  }

  /** Remember the decision (for corrections) and learn the voice from named speech. */
  noteDecision(verdict: AddresseeVerdict, text: string, language: DetectedLanguage) {
    const heard: Heard = { text, language, features: verdict.features, voice: this.currentVoice, at: Date.now() };
    if (verdict.directed) {
      this.lastAccepted = heard;
      if (verdict.namedJarvis) this.enrollCurrentVoice('named Kyora');
    } else {
      this.lastIgnored = heard;
      this.forOthers.push(Date.now());
    }
  }

  /** A sentence that bypassed the judgement (push-to-talk, typed) still counts as talking to Kyora. */
  noteDirected(text: string, language: DetectedLanguage) {
    this.lastAccepted = { text, language, features: {}, voice: this.currentVoice, at: Date.now() };
  }

  // Corrections -----------------------------------------------------------------------------------

  /** "I was talking to you": the last sentence set aside (within 90 s) is returned to be carried out. */
  async claimLastIgnored(): Promise<Heard | null> {
    const ignored = this.lastIgnored;
    if (!ignored || Date.now() - ignored.at >= 90_000) return null;
    const state = await this.core.call<any>('addressee.learn', { h: this.detector, features: ignored.features, directed: true, text: ignored.text });
    if (ignored.voice) await this.enroll(ignored.voice, 'correction');
    this.lastIgnored = null;
    this.forOthers = [];
    this.save(state);
    InputDiagnostics.note(`Addressee: learned that a sentence set aside was for me (${this.corrections} corrections)`);
    return ignored;
  }

  /** "I wasn't talking to you": the last sentence answered (within 60 s) was someone else's. */
  async disownLastAccepted(): Promise<boolean> {
    const accepted = this.lastAccepted;
    if (!accepted || Date.now() - accepted.at >= 60_000) return false;
    if (Object.keys(accepted.features).length) {
      const state = await this.core.call<any>('addressee.learn', { h: this.detector, features: accepted.features, directed: false, text: accepted.text });
      this.save(state);
    }
    this.lastAccepted = null;
    this.forOthers.push(Date.now());
    InputDiagnostics.note(`Addressee: learned that a sentence I answered was not for me (${this.corrections} corrections)`);
    return true;
  }

  async resetLearning() {
    const state = await this.core.call<any>('addressee.resetLearning', { h: this.detector });
    await this.core.call('sys.free', { h: this.profile }).catch(() => {});
    this.profile = (await this.core.call<{ h: string }>('voiceProfile.create', {})).h;
    this.profileState = { count: 0, mean: [], spread: [] };
    this.profileReady = false;
    this.save(state);
    this.records.setSetting('voiceProfile', JSON.stringify(this.profileState));
    InputDiagnostics.note('Addressee: learning reset');
  }

  // Camera cue --------------------------------------------------------------------------------------

  updateAttention(awake: boolean) {
    const a = this.attention;
    if (!a) return;
    if (this.attentionEnabled && awake) { if (!a.running) void a.start(); }
    else if (a.running) a.stop();
  }

  private save(state: any) {
    if (!state) return;
    this.corrections = state.corrections ?? this.corrections;
    this.detectorMode = state.mode ?? this.detectorMode;
    this.records.setSetting('addressee', JSON.stringify(state));
  }
}
