// The settings panel's values that are not part of the controller's observable state (Hologram/
// SettingsPanel.swift reads them from the records, UserDefaults, the voices and the models), and the
// changes it makes: standby after a conversation, the floating hologram, echo cancellation, starting
// with Windows, the smaller model, deep thinking, restarting the microphone, and the Windows settings
// pages for the microphone, the camera and the voices.
import { ipcMain, shell } from 'electron';
import type { CodingStats } from '../studio/CodingStats';
import fs from 'node:fs';
import path from 'node:path';
import { IPC, type CodingRun, type SettingsInfo, type SettingsRequest } from '../../shared/ipc';
import type { JarvisController } from '../agent/JarvisController';
import { isInstalled, JarvisPaths } from '../paths';
import type { ModelManager } from '../runtime/ModelManager';
import type { KokoroEngine } from '../voice/KokoroEngine';
import { SpeechInputService } from '../voice/SpeechInputService';
import type { SystemVoice } from '../voice/SystemVoice';
import { setStartsWithWindows, startsWithWindows } from '../windows/Shell';
import { Defaults } from './Defaults';
import { Log } from './log';

/** The latest run in Stats/coding-bench.json (CodingStats' history: an array of CodingBench.Run). */
export function lastCodingRun(json: string): CodingRun | null {
  let history: any;
  try { history = JSON.parse(json); } catch { return null; }
  if (!Array.isArray(history) || !history.length) return null;
  const run = history[history.length - 1];
  const results: any[] = Array.isArray(run?.results) ? run.results : [];
  const date = typeof run?.date === 'string' ? Date.parse(run.date) / 1000 : Number(run?.date);
  if (!Number.isFinite(date)) return null;
  const tiers = (['easy', 'medium', 'hard'] as const).map((tier) => {
    const r = results.filter((x) => x?.tier === tier);
    return { tier, passed: r.filter((x) => x?.passed === true).length, total: r.length };
  });
  return {
    date, engine: String(run?.engine ?? ''), total: results.length,
    passed: results.filter((x) => x?.passed === true).length, firstTry: results.filter((x) => x?.firstTry === true).length, tiers,
  };
}

export interface SettingsDeps {
  c: JarvisController;
  runtime: ModelManager;
  kokoro: KokoroEngine;
  systemVoice: SystemVoice;
  /** The floating hologram was switched on or off (the presence tile follows). */
  onPip?: (on: boolean) => void;
  /** The idle step of the runtime's reload (the model changes between turns). */
  idle: () => boolean;
  /** The coding benchmark on this PC's model (CodingStats). */
  coding?: CodingStats;
}

/** The floating hologram is on unless it was switched off (PresenceManager.pipEnabled). */
export function pipEnabled(c: JarvisController): boolean { return c.records.setting('pipEnabled') !== '0'; }

export function serveSettings(d: SettingsDeps) {
  const { c, runtime } = d;
  let codingMessage = '';

  const info = async (): Promise<SettingsInfo> => {
    const voices = await d.systemVoice.voices().catch(() => ({ korean: null, english: null }));
    let coding: CodingRun | null = null;
    try { coding = lastCodingRun(fs.readFileSync(path.join(JarvisPaths.stats, 'coding-bench.json'), 'utf8')); } catch { /* not measured */ }
    return {
      idleMinutes: Math.max(0, Math.min(60, Number(c.records.setting('idleMinutes') ?? '0') || 0)),
      pipEnabled: pipEnabled(c),
      echoCancellation: SpeechInputService.voiceProcessingPreferred,
      startsWithWindows: isInstalled ? startsWithWindows() : false,
      installed: isInstalled,
      ecoModel: Defaults.bool('KyoraEcoModel'),
      koreanVoice: voices.korean,
      englishFallbackVoice: voices.english,
      kokoroInstalled: d.kokoro.installed,
      addresseeVoice: c.addressee.voiceSummary,
      corrections: c.addressee.corrections,
      languageModel: {
        model: runtime.llmModel, backend: runtime.backend, status: runtime.llama.status, ready: runtime.llama.ready,
        tokensPerSecond: runtime.llama.tokensPerSecond,
      },
      recogniser: { model: runtime.recogniserModel, label: runtime.whisper.label, status: runtime.whisper.status, ready: runtime.whisper.ready },
      deepThinkInstalled: c.deepThink.installed,
      deepThinkStatus: c.deepThink.statusText,
      coding,
      codingMessage: d.coding?.message || codingMessage,
      codingProgress: d.coding?.running ? { done: d.coding.done, total: d.coding.total } : null,
    };
  };

  ipcMain.handle(IPC.settings, async (_e, r: SettingsRequest) => {
    const ko = c.currentLanguage === 'ko';
    switch (r?.kind) {
      case 'set':
        switch (r.key) {
          case 'idleMinutes':
            c.records.setSetting('idleMinutes', String(Math.max(0, Math.min(60, Math.round(Number(r.value) || 0)))));
            break;
          case 'pipEnabled':
            c.records.setSetting('pipEnabled', r.value ? '1' : '0');
            d.onPip?.(!!r.value);
            break;
          case 'echoCancellation':
            c.speechInput.setVoiceProcessing(!!r.value);
            c.speechInput.ensureListening(true);
            break;
          case 'startsWithWindows':
            if (isInstalled) setStartsWithWindows(!!r.value);
            break;
          case 'ecoModel':
            Defaults.set('KyoraEcoModel', !!r.value);
            Log.llm.info(`Smaller model ${r.value ? 'on' : 'off'}: the language model changes between turns`);
            void runtime.reload(d.idle);
            break;
          case 'deepThink':
            // As the original: on only where the model can think (here: a language model is installed).
            c.deepThinkEnabled = !!r.value && c.deepThink.installed;
            break;
        }
        break;
      case 'restartListening':
        c.speechInput.ensureListening(true);
        c.statusNote = ko ? '음성 인식을 다시 시작했습니다' : 'Listening restarted';
        break;
      case 'voiceSample':
        // The voice buttons: choose the voice and let it introduce itself.
        if (typeof r.voice === 'string' && /^bf_[a-z]+$/.test(r.voice)) {
          c.setEnglishVoice(r.voice);
          c.speech.speak('Good evening, sir. This is my voice.', 'en');
        }
        break;
      case 'measureCoding':
        // The 24 tasks on this PC's model, in the background (the settings panel shows the progress).
        if (d.coding) void d.coding.measure(ko);
        else codingMessage = ko ? '코딩 측정을 시작할 수 없습니다.' : 'The coding measurement cannot start.';
        break;
      case 'open': {
        const page = r.target === 'camera' ? 'ms-settings:privacy-webcam' : r.target === 'voices' ? 'ms-settings:speech' : 'ms-settings:privacy-microphone';
        await shell.openExternal(page).catch(() => {});
        break;
      }
      default:
        break;
    }
    return info();
  });
}
