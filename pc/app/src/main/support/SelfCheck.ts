// "Run a self-check" / "자가 진단해" (Support/SelfCheck.swift): Kyora checks everything it depends
// on and repairs what it can on the spot — listening that stopped, a stalled camera, screen sharing
// that ended, a language model or recogniser that stopped, the voices — then says, for each
// remaining problem, exactly where it is fixed.
//
// The iPad's checks map to the PC's: Windows' microphone and camera privacy settings for the iOS
// permissions; the speech model and whisper-server for the speech permission and the ko-KR / en-GB
// recognisers; llama-server for Apple Intelligence; the GPU (driver, memory, heat) and the desktop
// pinning for the Photos permission (shared screenshots and wallpapers need no permission here);
// Windows voices for iOS voices; battery saver for Low Power Mode. Order, levels, wording of the
// report and the spoken summary are the original's.
import fs from 'node:fs';
import * as electron from 'electron';
import type { JarvisController } from '../agent/JarvisController';
import { BUILD } from '../../shared/types';
import { JarvisPaths } from '../paths';
import { runPowerShell, isWindows } from '../platform/PowerShell';
import { InputDiagnostics } from './InputDiagnostics';
import { CrashLog } from './CrashLog';
import { StallSampler } from './StallSampler';
import { DeviceState } from './DeviceState';
import { Log } from './log';

export type Level = 'ok' | 'fixed' | 'warning' | 'problem';
const RANK: Record<Level, number> = { ok: 0, fixed: 1, warning: 2, problem: 3 };
const MARK: Record<Level, string> = { ok: '✓', fixed: '🔧', warning: '!', problem: '✗' };

export interface Item { level: Level; text: string }
export interface Report {
  items: Item[];
  /** Everything, one line per check (the chat message). */
  text: string;
  /** A short summary to speak. */
  spoken: string;
}

const item = (level: Level, text: string): Item => ({ level, text });
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

/** ByteCountFormatter (.file, adaptive): decimal units, 0 decimals up to KB, 1 for MB, 2 from GB. */
export function byteCount(bytes: number, ko: boolean): string {
  const units = ['bytes', 'KB', 'MB', 'GB', 'TB'];
  let value = bytes;
  let u = 0;
  while (value >= 1000 && u < units.length - 1) { value /= 1000; u++; }
  const digits = u <= 1 ? 0 : u === 2 ? 1 : 2;
  let text = value.toFixed(digits);
  if (text.includes('.')) text = text.replace(/0+$/, '').replace(/\.$/, '');
  if (u === 0) return ko ? `${text}바이트` : `${text} ${bytes === 1 ? 'byte' : 'bytes'}`;
  return ko ? `${text}${units[u]}` : `${text} ${units[u]}`;
}

type Privacy = 'granted' | 'denied' | 'unknown';

/** Windows' privacy switch for the microphone or the camera, as it applies to a desktop app:
 *  Electron's reading, and the consent store itself (device-wide, per user, desktop apps). */
async function privacy(kind: 'microphone' | 'camera'): Promise<Privacy> {
  let status: string = 'unknown';
  try { status = (electron as any).systemPreferences?.getMediaAccessStatus?.(kind) ?? 'unknown'; } catch { /* not supported here */ }
  if (status === 'denied' || status === 'restricted') return 'denied';
  if (!isWindows) return status === 'granted' ? 'granted' : 'unknown';
  const key = kind === 'camera' ? 'webcam' : 'microphone';
  try {
    const out = await runPowerShell(`
$base = 'Software\\Microsoft\\Windows\\CurrentVersion\\CapabilityAccessManager\\ConsentStore\\${key}'
$values = @()
foreach ($p in @("HKLM:\\$base", "HKCU:\\$base", "HKCU:\\$base\\NonPackaged")) {
  $v = (Get-ItemProperty -Path $p -Name Value -ErrorAction SilentlyContinue).Value
  if ($v) { $values += $v }
}
$values -join ','`, 8000);
    if (/deny/i.test(out)) return 'denied';
    return 'granted';
  } catch {
    return status === 'granted' ? 'granted' : 'unknown';
  }
}

/** Free bytes on the volume holding `dir` (-1 when it cannot be read). */
function freeBytes(dir: string): number {
  try {
    const s = fs.statfsSync(dir);
    return Number(s.bavail) * Number(s.bsize);
  } catch { return -1; }
}

export const SelfCheck = {
  async run(c: JarvisController, ko: boolean): Promise<Report> {
    const items: Item[] = [];
    items.push(item('ok', (ko ? '실행 중인 빌드: ' : 'Running build: ') + BUILD));
    items.push(await this.microphone(ko));
    items.push(this.speechModel(c, ko));
    items.push(...await this.recogniser(c, ko));
    items.push(await this.listening(c, ko));
    items.push(...this.input(c, ko));
    items.push(await this.languageModel(c, ko));
    items.push(...await this.vision(c, ko));
    items.push(...this.display(c, ko));
    items.push(await this.voices(c, ko));
    items.push(this.storage(c, ko));
    items.push(...this.lastSession(c, ko));
    items.push(this.power(ko));
    return this.report(items, ko);
  },

  // MARK: Checks

  async microphone(ko: boolean): Promise<Item> {
    switch (await privacy('microphone')) {
      case 'granted': return item('ok', ko ? '마이크 권한: 허용됨' : 'Microphone permission: allowed');
      case 'denied':
        return item('problem', ko
          ? "마이크 권한이 꺼져 있습니다 — 설정 › 개인 정보 및 보안 › 마이크에서 '마이크 액세스'와 '데스크톱 앱이 마이크에 액세스하도록 허용'을 켜 주십시오"
          : "Microphone permission is off — turn on 'Microphone access' and 'Let desktop apps access your microphone' in Settings › Privacy & security › Microphone");
      default: return item('ok', ko ? '마이크 권한: 확인할 수 없음' : 'Microphone permission: could not be read');
    }
  },

  /** The speech model takes the place of the iPad's speech-recognition permission. */
  speechModel(c: JarvisController, ko: boolean): Item {
    const model = c.runtime?.recogniserModel;
    if (model) return item('ok', ko ? `음성 인식 모델: ${model} 설치됨` : `Speech model: ${model} installed`);
    return item('problem', ko
      ? '음성 인식 모델이 아직 없습니다 — 첫 부팅 패널(또는 설정 › 모델)에서 내려받아 주십시오'
      : "The speech model isn't installed yet — download it in the first-boot panel (or Settings › Models)");
  },

  /** whisper-server, which recognises both Korean and English (the iPad had one recogniser each). */
  async recogniser(c: JarvisController, ko: boolean): Promise<Item[]> {
    const rt = c.runtime;
    if (!rt?.recogniserModel) return [];
    const s = c.speechInput;
    const where = s.recogniserOnGPU === false ? 'CPU' : 'GPU';
    if (s.recogniserReady) {
      return [item('ok', ko ? `한국어·영어 음성 인식: 이 PC에서 작동 (whisper, ${where})` : `Korean and English speech recognition: on this PC (whisper, ${where})`)];
    }
    if (s.recogniserStatus.startsWith('loading')) {
      return [item('warning', ko ? '음성 인식기를 지금 쓸 수 없습니다 (모델을 불러오는 중입니다)' : 'The speech recogniser is unavailable right now (the model is loading)')];
    }
    const back = await rt.restart('whisper');
    Log.agent.info(`Self-check: speech recogniser restarted (${back ? 'working' : 'not yet'})`);
    if (back) return [item('fixed', ko ? '음성 인식기가 멈춰 있어서 다시 시작했습니다' : 'The speech recogniser had stopped — restarted it')];
    return [item('problem', ko
      ? `음성 인식기를 시작하지 못했습니다 (${s.recogniserStatus}) — 입력 점검에서 '인식기 바꾸기'로 CPU에서 실행해 보십시오`
      : `The speech recogniser could not be started (${s.recogniserStatus}) — try 'switch recogniser' in the input check to run it on the CPU`)];
  },

  /** What the input check shows: the recogniser in use, the microphone signal, the text field. */
  input(c: JarvisController, ko: boolean): Item[] {
    const d = InputDiagnostics;
    const none = ko ? '아직 없음' : 'none yet';
    const words = d.lastWords ? d.stamp(d.lastWords) : none;
    return [
      item('ok', (ko ? '인식기: ' : 'Recogniser: ') + c.speechInput.diagnosticsSummary),
      item('ok', (ko ? '마이크 신호: ' : 'Microphone signal: ') + c.speechInput.microphoneSummary),
      item(d.lastWords == null ? 'warning' : 'ok', (ko ? '마지막으로 알아들은 말: ' : 'Last words recognised: ') + words),
      item(d.fieldSize.includes('narrow') ? 'problem' : 'ok', (ko ? '입력칸: ' : 'Text field: ') + d.fieldSize),
      item('ok', ko ? '자세한 입력 점검: 대화창 아래 상태 줄을 누르십시오 (Logs › input.txt)' : 'Full input check: click the status line under the chat (Logs › input.txt)'),
    ];
  },

  /** Listening that stopped while Kyora is awake is restarted. */
  async listening(c: JarvisController, ko: boolean): Promise<Item> {
    if (!c.isAwake) return item('ok', ko ? '듣기: 잠든 상태 ("웨이크 업 쿄라"로 깨웁니다)' : 'Listening: asleep ("Wake up Kyora" wakes me)');
    if (c.micMuted) return item('warning', ko ? '마이크가 음소거되어 있습니다 ("마이크 켜")' : 'The microphone is muted ("unmute the mic")');
    if (c.speechInput.isRunning && c.speechInput.isCapturing) return item('ok', ko ? '듣기: 작동 중' : 'Listening: working');
    c.speechInput.ensureListening(true);
    await sleep(1500);
    const back = c.speechInput.isRunning && c.speechInput.isCapturing;
    Log.agent.info(`Self-check: listening restarted (${back ? 'working' : 'not yet'})`);
    if (back) return item('fixed', ko ? '듣기가 멈춰 있어서 다시 시작했습니다' : 'Listening had stopped — restarted');
    return item('problem', ko ? '듣기를 다시 시작하지 못했습니다 — 다른 앱이 마이크를 쓰고 있지 않은지 확인해 주십시오'
      : 'Listening could not be restarted — check that no other app is using the microphone');
  },

  /** llama-server, in place of Apple Intelligence. */
  async languageModel(c: JarvisController, ko: boolean): Promise<Item> {
    const rt = c.runtime;
    if (!rt?.llmModel) {
      return item('warning', ko ? '언어 모델이 아직 설치되지 않았습니다 — 첫 부팅 패널에서 내려받습니다 (명령·템플릿은 계속 작동합니다)'
        : "The language model isn't installed yet — the first-boot panel downloads it (commands and templates keep working)");
    }
    const s = rt.llama;
    if (s.ready) {
      const speed = s.tokensPerSecond ? (ko ? ` · 초당 ${s.tokensPerSecond.toFixed(0)}토큰` : ` · ${s.tokensPerSecond.toFixed(0)} tokens/s`) : '';
      return item('ok', ko ? `언어 모델: ${rt.llmModel} (이 PC, ${rt.backend}) 사용 가능${speed}` : `Language model: ${rt.llmModel} (this PC, ${rt.backend}) available${speed}`);
    }
    if (s.status.startsWith('loading')) {
      return item('warning', ko ? '언어 모델을 불러오는 중입니다 (명령·템플릿은 계속 작동합니다)' : 'The language model is still loading (commands and templates keep working)');
    }
    const back = await rt.restart('llama');
    Log.agent.info(`Self-check: language model restarted (${back ? 'working' : 'not yet'})`);
    if (back) return item('fixed', ko ? '언어 모델이 멈춰 있어서 다시 시작했습니다' : 'The language model had stopped — restarted it');
    return item('problem', ko
      ? `언어 모델을 시작하지 못했습니다 (${s.status}) — 설정 › 모델에서 상태를 확인해 주십시오 (명령·템플릿은 계속 작동합니다)`
      : `The language model could not be started (${s.status}) — check it in Settings › Models (commands and templates keep working)`);
  },

  /** A camera that stopped delivering frames, or screen sharing that stopped, is restarted. */
  async vision(c: JarvisController, ko: boolean): Promise<Item[]> {
    const items: Item[] = [];
    if ((await privacy('camera')) === 'denied') {
      items.push(item('warning', ko ? '카메라 권한이 꺼져 있습니다 (비전·손 인식에 필요) — 설정 › 개인 정보 및 보안 › 카메라'
        : 'Camera permission is off (needed for vision and hand tracking) — Settings › Privacy & security › Camera'));
    }
    if (c.vision.isOn) {
      const age = c.vision.latestAt ? (Date.now() - c.vision.latestAt) / 1000 : Infinity;
      if (age > 15) {
        c.vision.stop();
        const started = await c.vision.start();
        items.push(item(started ? 'fixed' : 'problem', started ? (ko ? '카메라 영상이 멈춰 있어서 카메라를 다시 켰습니다' : 'The camera had stalled — restarted it') : c.vision.whyNotOn(ko)));
      } else {
        items.push(item('ok', ko ? '카메라 비전: 작동 중' : 'Camera vision: working'));
      }
    }
    if (c.screenShare.isSharing) {
      const age = c.screenShare.latestAt ? (Date.now() - c.screenShare.latestAt) / 1000 : Infinity;
      if (age > 15) {
        c.screenShare.stop();
        await c.screenShare.start(ko);
        items.push(item('fixed', ko ? '화면 공유가 멈춰 있어서 다시 시작했습니다' : 'Screen sharing had stalled — restarted it'));
      } else {
        items.push(item('ok', ko ? '화면 공유: 작동 중' : 'Screen sharing: working'));
      }
    }
    return items;
  },

  /** The GPU and the desktop pinning (where the iPad checked the Photos permission). */
  display(c: JarvisController, ko: boolean): Item[] {
    const items: Item[] = [];
    const name = DeviceState.gpuName;
    if (!name) {
      items.push(item('warning', ko ? 'NVIDIA GPU를 찾지 못했습니다 — 그래픽 드라이버를 설치하면 언어 모델과 음성 인식이 훨씬 빨라집니다 (지금은 CPU로 작동)'
        : 'No NVIDIA GPU found — installing its graphics driver makes the language model and speech recognition much faster (running on the CPU now)'));
    } else {
      const total = DeviceState.vramTotalMiB ?? 0, used = DeviceState.vramUsedMiB ?? 0;
      const temp = DeviceState.gpuTemperature;
      const memory = total ? ` · VRAM ${(used / 1024).toFixed(1)}/${(total / 1024).toFixed(1)} GB` : '';
      const heat = temp != null ? ` · ${temp}°C` : '';
      if (total && total - used < 300) {
        items.push(item('warning', ko ? `GPU 메모리가 거의 찼습니다 (${name}${memory}) — 다른 프로그램(게임 등)을 닫으면 쿄라가 빨라집니다`
          : `GPU memory is nearly full (${name}${memory}) — closing other programs (games) speeds Kyora up`));
      } else if (c.runtime && c.runtime.llama.ready && c.runtime.backend === 'CPU') {
        items.push(item('warning', ko ? `GPU가 있지만 언어 모델이 CPU로 작동합니다 (${name}) — 그래픽 드라이버를 최신으로 업데이트해 주십시오`
          : `There is a GPU, but the language model runs on the CPU (${name}) — please update the graphics driver`));
      } else {
        items.push(item('ok', `GPU: ${name}${memory}${heat}`));
      }
    }
    const mode = c.desktopMode;
    if (mode === 'wallpaper' || mode === 'starting') {
      items.push(item('ok', ko ? `바탕화면 고정: ${mode === 'wallpaper' ? '아이콘 뒤에 표시 중' : '준비 중'}` : `Desktop pinning: ${mode === 'wallpaper' ? 'shown behind the icons' : 'starting'}`));
    } else {
      items.push(item('warning', ko ? `바탕화면 고정: 대체 모드 (${mode}) — 이 Windows 빌드에서는 아이콘 뒤에 붙일 수 없었습니다`
        : `Desktop pinning: fallback mode (${mode}) — this Windows build would not take Kyora behind the icons`));
    }
    return items;
  },

  /** The voices are re-read (and a Kokoro voice that failed to load is loaded again). */
  async voices(c: JarvisController, ko: boolean): Promise<Item> {
    let reloaded = false;
    if (c.kokoroStatus.startsWith('Load failed')) {
      await c.loadKokoroIfInstalled();
      reloaded = c.kokoroStatus.startsWith('Ready');
    }
    const v = await c.speech.voiceStatus(true);
    if (v.korean && v.english) {
      const text = ko ? `음성: 한국어·영어 준비됨 (Kokoro: ${c.kokoroStatus} · 한국어: ${v.korean})` : `Voices: Korean and English ready (Kokoro: ${c.kokoroStatus} · Korean: ${v.korean})`;
      return reloaded ? item('fixed', (ko ? '영어 음성(Kokoro)을 다시 불러왔습니다 — ' : 'Reloaded the English voice (Kokoro) — ') + text) : item('ok', text);
    }
    const missing: string[] = [];
    if (!v.korean) missing.push(ko ? '한국어' : 'Korean');
    if (!v.english) missing.push(ko ? '영어' : 'English');
    const list = missing.join(', ');
    return item('warning', ko ? `${list} 음성이 아직 없습니다 — 설정 › 시간 및 언어 › 음성 › 음성 관리에서 추가할 수 있습니다`
      : `No ${list} voice yet — add one in Settings › Time & language › Speech › Manage voices`);
  },

  /** Free space where the records live and where the models live (the lower of the two). */
  storage(c: JarvisController, ko: boolean): Item {
    const places = [JarvisPaths.root, c.runtime?.modelsDirectory].filter((p): p is string => !!p);
    const readings = places.map(freeBytes).filter((b) => b >= 0);
    if (!readings.length) return item('ok', ko ? '저장 공간: 확인할 수 없음' : 'Storage: could not be read');
    const free = Math.min(...readings);
    const text = byteCount(free, ko);
    if (free < 1_000_000_000) {
      return item('warning', ko ? `저장 공간이 ${text}밖에 없습니다 — 모델·녹음 저장에 문제가 생길 수 있습니다` : `Only ${text} of storage left — models and recordings may fail to save`);
    }
    return item('ok', ko ? `저장 공간: ${text} 남음` : `Storage: ${text} free`);
  },

  lastSession(c: JarvisController, ko: boolean): Item[] {
    const items: Item[] = [];
    const report = CrashLog.previousReport;
    if (report) {
      const where = report.split('\n')[0] ?? '';
      items.push(item('warning', ko ? `지난 세션이 비정상 종료되었습니다 (기록: ${where}) — 기록 패널에 자세한 내용이 있습니다`
        : `The last session ended abnormally (${where}) — details are in the history panel`));
    }
    const stalls = StallSampler.recentReports;
    const latest = stalls[0];
    if (latest) {
      const firstLine = latest.split('\n')[0] ?? latest;
      items.push(item('warning', ko ? `화면 멈춤을 ${stalls.length}번 기록했습니다 (${firstLine}) — 문서 › Kyora › Logs › stalls.txt를 보내 주시면 고칠 수 있습니다`
        : `Recorded ${stalls.length} screen freeze(s) (${firstLine}) — Documents › Kyora › Logs › stalls.txt shows where`));
    } else if (c.worstStall > 2) {
      const seconds = c.worstStall.toFixed(1);
      items.push(item('warning', ko ? `이번 세션에 화면이 ${seconds}초 멈춘 적이 있습니다 (마지막 단계: ${CrashLog.lastMainStep})`
        : `The screen froze for ${seconds} s once this session (last step: ${CrashLog.lastMainStep})`));
    }
    if (!items.length) items.push(item('ok', ko ? '이번·지난 세션: 멈춤이나 비정상 종료 없음' : 'This and the last session: no freezes or crashes'));
    return items;
  },

  power(ko: boolean): Item {
    const body = DeviceState.body();
    if (body.thermalState >= 2) {
      return item('warning', ko ? '기기가 뜨겁습니다 — 3D와 신경망 시뮬레이션을 줄이고 있습니다' : 'The device is hot — 3D and the neural simulation are being reduced');
    }
    if (body.lowPowerMode) {
      return item('warning', ko ? '절전 모드가 켜져 있습니다 — 백그라운드 청취와 언어 모델이 느려질 수 있습니다' : 'Battery saver is on — background listening and the language model may be slower');
    }
    if (!DeviceState.onAC) {
      const percent = Math.round(body.batteryLevel * 100);
      return item('ok', ko ? `온도·전원: 정상 (배터리 ${percent}% — 전원을 연결하면 최대 성능으로 작동합니다)` : `Temperature and power: normal (battery ${percent}% — plugged in, Kyora runs at full power)`);
    }
    return item('ok', ko ? '온도·전원: 정상' : 'Temperature and power: normal');
  },

  // MARK: Report

  report(items: Item[], ko: boolean): Report {
    const fixed = items.filter((i) => i.level === 'fixed').length;
    const problems = items.filter((i) => i.level === 'problem').length;
    const warnings = items.filter((i) => i.level === 'warning').length;
    const lines = [ko ? '자가 진단 결과:' : 'Self-check:'];
    for (const i of [...items].sort((a, b) => RANK[b.level] - RANK[a.level])) lines.push(`${MARK[i.level]} ${i.text}`);
    let spoken: string;
    if (problems === 0 && warnings === 0) {
      spoken = fixed === 0
        ? (ko ? '모든 시스템이 정상입니다.' : 'All systems are working, sir.')
        : (ko ? `문제 ${fixed}개를 고쳤고, 이제 모든 시스템이 정상입니다.` : `I fixed ${fixed} problem${fixed === 1 ? '' : 's'}, sir. Everything is working now.`);
    } else {
      const parts: string[] = [];
      if (fixed > 0) parts.push(ko ? `${fixed}개를 고쳤습니다` : `I fixed ${fixed}`);
      if (problems > 0) parts.push(ko ? `직접 고치셔야 할 문제가 ${problems}개 있습니다` : `${problems} need${problems === 1 ? 's' : ''} your attention`);
      if (warnings > 0) parts.push(ko ? `참고할 사항이 ${warnings}개 있습니다` : `${warnings} note${warnings === 1 ? '' : 's'}`);
      spoken = ko ? '자가 진단을 마쳤습니다. ' + parts.join(', ') + '. 자세한 내용은 화면에 있습니다.'
        : 'Self-check complete, sir. ' + parts.join(', ') + '. The details are on screen.';
    }
    Log.agent.info(`Self-check: ${items.length} checks, ${fixed} fixed, ${problems} problems, ${warnings} notes`);
    return { items, text: lines.join('\n'), spoken };
  },
};
