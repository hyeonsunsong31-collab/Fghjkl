// Direct device controls (Tools/DeviceControls.swift), the Windows way: screen brightness (WMI),
// output volume (Core Audio), battery (GetSystemPowerStatus) — all through the desktop helper,
// with PowerShell where the helper is missing — and timers and alarms as Windows notifications
// that Kyora keeps on disk, so they still ring after a restart.
import { Notification, app } from 'electron';
import { randomUUID } from 'node:crypto';
import type { DetectedLanguage } from '../../shared/types';
import { DesktopHelper } from '../platform/DesktopHelper';
import { runPowerShell } from '../platform/PowerShell';
import { DeviceState } from '../support/DeviceState';
import { Defaults } from '../support/Defaults';
import { Log } from '../support/log';

interface ScheduledAlert { id: string; at: number; title: string; body: string; kind: 'timer' | 'alarm' }

const clamp01 = (v: number) => Math.max(0, Math.min(1, v));

/** Local notifications that survive restarts (the iPad's UNNotificationRequests). */
class AlertScheduler {
  private static readonly key = 'KyoraScheduledAlerts';
  private timers = new Map<string, NodeJS.Timeout>();
  /** Shown in the conversation as well (set by the controller). */
  onFire?: (alert: { title: string; body: string; kind: 'timer' | 'alarm' }) => void;

  private load(): ScheduledAlert[] { return Defaults.get<ScheduledAlert[]>(AlertScheduler.key) ?? []; }
  private save(list: ScheduledAlert[]) { Defaults.set(AlertScheduler.key, list); }

  /** Arms every saved alert (at launch). Alerts missed by up to 10 minutes while the PC was off
   *  still ring once; older ones are dropped. */
  restore() {
    const now = Date.now();
    const keep = this.load().filter((a) => a.at > now - 10 * 60_000);
    this.save(keep);
    for (const a of keep) this.arm(a);
  }

  add(alert: Omit<ScheduledAlert, 'id'> & { id?: string }): boolean {
    const a: ScheduledAlert = { ...alert, id: alert.id ?? randomUUID() };
    const list = this.load().filter((x) => x.id !== a.id);
    list.push(a);
    this.save(list);
    this.arm(a);
    return true;
  }

  private arm(a: ScheduledAlert) {
    clearTimeout(this.timers.get(a.id));
    const delay = Math.max(0, a.at - Date.now());
    // setTimeout holds at most ~24.8 days; re-arm for longer waits.
    const t = setTimeout(() => (delay > 2_000_000_000 ? this.arm(a) : this.fire(a)), Math.min(delay, 2_000_000_000));
    this.timers.set(a.id, t);
  }

  private fire(a: ScheduledAlert) {
    this.timers.delete(a.id);
    this.save(this.load().filter((x) => x.id !== a.id));
    Log.tools.info(`${a.kind} fired`);
    try {
      if (Notification.isSupported()) {
        const n = new Notification({ title: a.title, body: a.body, silent: false, urgency: 'critical', timeoutType: 'never' });
        n.on('click', () => app.focus({ steal: true }));
        n.show();
      }
    } catch { /* notifications unavailable */ }
    this.onFire?.({ title: a.title, body: a.body, kind: a.kind });
  }
}

class DeviceControlsImpl {
  readonly alerts = new AlertScheduler();

  // MARK: Torch

  /** PCs have no torch: the original's failure, in the user's language. */
  setTorch(_on: boolean, ko: boolean): [boolean, string] {
    return [false, ko ? '이 기기에는 손전등이 없습니다.' : 'This device has no torch.'];
  }

  // MARK: Brightness

  private async brightness(): Promise<number | null> {
    try { return clamp01((await DesktopHelper.call<{ level: number }>('brightness.get')).level); } catch { /* fall back */ }
    try {
      const out = await runPowerShell('(Get-CimInstance -Namespace root/WMI -ClassName WmiMonitorBrightness | Select-Object -First 1).CurrentBrightness');
      const v = Number(out);
      return Number.isFinite(v) ? clamp01(v / 100) : null;
    } catch { return null; }
  }

  /** Returns the brightness set (0…1). External monitors without DDC/CI keep theirs. */
  async setBrightness(level: number | null, delta: number | null): Promise<number> {
    let value = (await this.brightness()) ?? 0.5;
    if (level != null) value = level;
    if (delta != null) value += delta;
    value = clamp01(value);
    try {
      await DesktopHelper.call('brightness.set', { level: value });
    } catch {
      try {
        await runPowerShell(`(Get-CimInstance -Namespace root/WMI -ClassName WmiMonitorBrightnessMethods | Select-Object -First 1) | Invoke-CimMethod -MethodName WmiSetBrightness -Arguments @{Timeout=1;Brightness=${Math.round(value * 100)}} | Out-Null`);
      } catch (e: any) { Log.tools.error(`Brightness: ${e?.message ?? e}`); }
    }
    return value;
  }

  // MARK: Volume

  /** Returns the output volume set (0…1). */
  async setVolume(level: number | null, delta: number | null): Promise<number> {
    let current = 0.5;
    try { current = clamp01((await DesktopHelper.call<{ level: number }>('volume.get')).level); } catch { /* unknown */ }
    let value = current;
    if (level != null) value = level;
    if (delta != null) value += delta;
    value = clamp01(value);
    try { await DesktopHelper.call('volume.set', { level: value }); } catch (e: any) { Log.tools.error(`Volume: ${e?.message ?? e}`); }
    return value;
  }

  // MARK: Status

  batteryDescription(language: DetectedLanguage): string {
    const body = DeviceState.body();
    const pct = Math.round(body.batteryLevel * 100);
    if (language === 'ko') return `배터리는 ${pct}퍼센트입니다` + (body.isCharging ? ', 충전 중입니다.' : '.');
    return `The battery is at ${pct} per cent` + (body.isCharging ? ' and charging, sir.' : ', sir.');
  }

  /** ko "a h시 m분" (오후 3시 5분), en_GB "h:mm a" (3:05 pm). */
  timeDescription(language: DetectedLanguage, now = new Date()): string {
    const h = now.getHours(), m = now.getMinutes();
    const h12 = h % 12 === 0 ? 12 : h % 12;
    if (language === 'ko') return `지금은 ${h < 12 ? '오전' : '오후'} ${h12}시 ${m}분입니다.`;
    return `It's ${h12}:${String(m).padStart(2, '0')} ${h < 12 ? 'am' : 'pm'}, sir.`;
  }

  /** ko "M월 d일 EEEE" (12월 7일 월요일), en_GB "EEEE d MMMM" (Monday 7 December). */
  dateDescription(language: DetectedLanguage, now = new Date()): string {
    if (language === 'ko') {
      const weekday = new Intl.DateTimeFormat('ko-KR', { weekday: 'long' }).format(now);
      return `오늘은 ${now.getMonth() + 1}월 ${now.getDate()}일 ${weekday}입니다.`;
    }
    const weekday = new Intl.DateTimeFormat('en-GB', { weekday: 'long' }).format(now);
    const month = new Intl.DateTimeFormat('en-GB', { month: 'long' }).format(now);
    return `Today is ${weekday} ${now.getDate()} ${month}, sir.`;
  }

  // MARK: Timers & alarms

  async scheduleTimer(seconds: number, language: DetectedLanguage): Promise<boolean> {
    if (!(seconds > 0)) return false;
    return this.alerts.add({
      at: Date.now() + seconds * 1000, kind: 'timer', title: 'Kyora',
      body: language === 'ko' ? '타이머가 끝났습니다.' : 'Your timer has finished, sir.',
    });
  }

  /** The next time the clock shows hour:minute (today or tomorrow), as UNCalendarNotificationTrigger. */
  async scheduleAlarm(hour: number, minute: number, language: DetectedLanguage): Promise<boolean> {
    const at = new Date();
    at.setHours(hour, minute, 0, 0);
    if (at.getTime() <= Date.now()) at.setDate(at.getDate() + 1);
    return this.alerts.add({
      id: `alarm-${hour}-${minute}`, at: at.getTime(), kind: 'alarm', title: 'Kyora',
      body: language === 'ko' ? '알람 시간입니다.' : "Good morning, sir. It's time.",
    });
  }
}

export const DeviceControls = new DeviceControlsImpl();
