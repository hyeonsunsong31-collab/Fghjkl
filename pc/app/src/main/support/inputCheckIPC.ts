// The input check (Hologram/InputCheckView.swift): what the text field, the microphone and the
// recogniser are doing right now, a second field to type into, the latest input events, what the
// start-up guard switched off, and the actions (listen again, switch the recogniser, copy the report,
// open the microphone privacy page). The iPad's speech-recognition permission becomes the speech
// model being installed; its keyboard row tells the input overlay's state.
import { clipboard, ipcMain, shell } from 'electron';
import { IPC, type InputCheckInfo, type InputCheckRequest } from '../../shared/ipc';
import type { JarvisController } from '../agent/JarvisController';
import type { CoreAPI } from '../core/CoreAPI';
import { privacyAccess } from '../platform/Privacy';
import type { ModelManager } from '../runtime/ModelManager';
import { Defaults } from './Defaults';
import { BuildInfo, InputDiagnostics } from './InputDiagnostics';
import { StartupGuard } from './StartupGuard';

/** The Kyora keyboard's mode (KeyboardRouter.modeKey). */
export const KEYBOARD_MODE_KEY = 'JarvisOwnKeyboard';
export function keyboardMode(): 'auto' | 'always' | 'off' {
  const m = Defaults.string(KEYBOARD_MODE_KEY);
  return m === 'always' || m === 'off' ? m : 'auto';
}

export function serveInputCheck(c: JarvisController, runtime: ModelManager, api: CoreAPI) {
  let copied = false;
  const cueNames = new Map<string, string>();
  const cueName = async (key: string, ko: boolean) => {
    const id = `${ko ? 'ko' : 'en'}:${key}`;
    if (!cueNames.has(id)) cueNames.set(id, await api.call<{ value: string }>('addressee.cueName', { key, korean: ko }).then((r) => r.value).catch(() => key));
    return cueNames.get(id)!;
  };

  const info = async (): Promise<InputCheckInfo> => {
    const ko = c.currentLanguage === 'ko';
    const mic = await privacyAccess('microphone').catch(() => 'unknown' as const);
    const micText = mic === 'granted' ? 'granted' : mic === 'denied' ? 'DENIED' : 'unknown';
    const speech = runtime.recogniserModel ? `${runtime.recogniserModel} · ${runtime.whisper.status}` : (ko ? '음성 인식 모델 없음 (첫 부팅 다운로드)' : 'no speech model yet (first-boot download)');
    const state = c.micMuted ? (ko ? '마이크 꺼짐' : 'microphone off') : `${c.voiceState.kind} · ${c.isAwake ? (ko ? '깨어 있음' : 'awake') : (ko ? '대기' : 'asleep')}`;
    const words = InputDiagnostics.lastWords ? Math.round((Date.now() - InputDiagnostics.lastWords) / 1000) : null;
    const v = c.addressee.lastVerdict;
    let addressee: string = c.addresseeMode;
    if (v) {
      const cues = (await Promise.all(v.cues.map((k) => cueName(k, ko)))).join(', ');
      addressee += ` · ${v.directed ? (ko ? '제게' : 'for me') : (ko ? '다른 분께' : 'someone else')} ${v.probability.toFixed(2)}${cues ? ': ' + cues : ''}`;
    }
    return {
      build: BuildInfo.label,
      rows: [
        { key: 'mic', ko: '마이크 권한', en: 'Microphone permission', value: micText },
        { key: 'speech', ko: '음성 인식 모델', en: 'Speech model', value: speech },
        { key: 'state', ko: '듣기 상태', en: 'Listening', value: state },
        { key: 'recogniser', ko: '인식기', en: 'Recogniser', value: c.speechInput.diagnosticsSummary },
        { key: 'signal', ko: '마이크 신호', en: 'Microphone signal', value: c.speechInput.microphoneSummary },
        { key: 'words', ko: '마지막으로 들은 단어', en: 'Last words heard', value: words === null ? (ko ? '아직 없음' : 'none yet') : ko ? `${words}초 전` : `${words} s ago` },
        { key: 'error', ko: '마지막 오류', en: 'Last error', value: InputDiagnostics.lastError || '—' },
        { key: 'field', ko: '입력칸 크기', en: 'Text field', value: InputDiagnostics.fieldSize },
        { key: 'keyboard', ko: '키보드', en: 'Keyboard', value: InputDiagnostics.keyboard },
        { key: 'addressee', ko: '누구에게 한 말인지', en: 'Addressee', value: addressee },
        { key: 'voice', ko: '목소리 학습', en: 'Voice profile', value: c.addressee.voiceSummary },
      ],
      events: InputDiagnostics.events.slice(-40).reverse().map((e) => ({ stamp: InputDiagnostics.stamp(e.time), text: e.text })),
      startup: { previousFailure: StartupGuard.previousFailure, disabled: [...StartupGuard.disabled].sort() },
      keyboardMode: keyboardMode(),
      copied,
    };
  };

  ipcMain.handle(IPC.inputCheck, async (_e, r: InputCheckRequest) => {
    switch (r?.kind) {
      case 'get':
        break;
      case 'send': {
        const text = typeof r.text === 'string' ? r.text.trim() : '';
        if (text) {
          InputDiagnostics.note(`Input check: typing test sent (${Array.from(text).length} characters)`);
          c.submit(text, 'text');
        }
        break;
      }
      case 'listen':
        c.listenNow();
        InputDiagnostics.note('Input check: listening restarted');
        break;
      case 'switchRecogniser':
        c.speechInput.switchEngine();
        break;
      case 'copy':
        clipboard.writeText(InputDiagnostics.report(c.speechInput.diagnosticsSummary, c.speechInput.microphoneSummary));
        copied = true;
        break;
      case 'privacy':
        await shell.openExternal('ms-settings:privacy-microphone').catch(() => {});
        break;
      case 'enable':
        if (typeof r.step === 'string') c.enableStartupStep(r.step);
        break;
      case 'keyboard':
        if (r.mode === 'auto' || r.mode === 'always' || r.mode === 'off') Defaults.set(KEYBOARD_MODE_KEY, r.mode);
        break;
    }
    return info();
  });

  /** The sheet opened: a fresh "copied" and a note in the log, as the original's onAppear. */
  return { opened() { copied = false; InputDiagnostics.note('Input check opened'); } };
}
