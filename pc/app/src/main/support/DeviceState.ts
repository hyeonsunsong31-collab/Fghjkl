// The device "body" the hypothalamus regulates against (Support/DeviceState.swift), read from
// Windows: battery and charger (GetSystemPowerStatus), battery saver (= iPad Low Power Mode) and a
// thermal state 0–3 from the GPU temperature (nvidia-smi) — the laptop's real heat source.
import os from 'node:os';
import { execFile } from 'node:child_process';
import type { BodyState } from '../core/CoreAPI';

export interface PowerStatus { batteryPercent: number | null; onAC: boolean; batterySaver: boolean }

class DeviceStateImpl {
  private power: PowerStatus = { batteryPercent: null, onAC: true, batterySaver: false };
  private gpuTemp: number | null = null;
  gpuName: string | null = null;
  vramTotalMiB: number | null = null;
  vramUsedMiB: number | null = null;
  /** Supplied by the desktop helper (KyoraDesktop.exe) on Windows. */
  powerSource?: () => Promise<PowerStatus | null>;
  private timer?: NodeJS.Timeout;

  start() {
    if (this.timer) return;
    const poll = async () => {
      try { const p = await this.powerSource?.(); if (p) this.power = p; } catch { /* keep the last reading */ }
      await this.pollGPU();
    };
    void poll();
    this.timer = setInterval(() => void poll(), 15_000);
    this.timer.unref();
  }

  stop() { if (this.timer) clearInterval(this.timer); this.timer = undefined; }

  private pollGPU(): Promise<void> {
    return new Promise((resolve) => {
      execFile('nvidia-smi', ['--query-gpu=temperature.gpu,name,memory.total,memory.used', '--format=csv,noheader,nounits'],
        { timeout: 5000, windowsHide: true }, (err, stdout) => {
          if (!err) {
            const [temp, name, total, used] = stdout.split('\n')[0].split(',').map((s) => s.trim());
            this.gpuTemp = Number(temp) || null;
            this.gpuName = name || null;
            this.vramTotalMiB = Number(total) || null;
            this.vramUsedMiB = Number(used) || null;
          }
          resolve();
        });
    });
  }

  /** The NVIDIA card's free memory now, in MiB (null without one): read when a model is about to load. */
  freeVRAM(): Promise<number | null> {
    return new Promise((resolve) => {
      execFile('nvidia-smi', ['--query-gpu=memory.free', '--format=csv,noheader,nounits'], { timeout: 5000, windowsHide: true }, (err, stdout) => {
        const free = Number(String(stdout).split('\n')[0]?.trim());
        resolve(!err && Number.isFinite(free) ? free : null);
      });
    });
  }

  /** 0 nominal · 1 fair · 2 serious · 3 critical (GPU < 75 / 75–83 / 83–87 / ≥ 87 °C). */
  get thermalState(): number {
    const t = this.gpuTemp;
    if (t == null) return 0;
    if (t >= 87) return 3;
    if (t >= 83) return 2;
    if (t >= 75) return 1;
    return 0;
  }

  get onAC(): boolean { return this.power.onAC; }
  get powerStatus(): PowerStatus { return { ...this.power }; }
  get gpuTemperature(): number | null { return this.gpuTemp; }

  body(): BodyState {
    const level = this.power.batteryPercent == null ? 1 : Math.max(0, Math.min(1, this.power.batteryPercent / 100));
    return { batteryLevel: level, isCharging: this.power.onAC, thermalState: this.thermalState, lowPowerMode: this.power.batterySaver };
  }

  get deviceName(): string { return 'Windows PC'; }
  get physicalMemoryGB(): number { return os.totalmem() / 1_073_741_824; }
}

export const DeviceState = new DeviceStateImpl();
