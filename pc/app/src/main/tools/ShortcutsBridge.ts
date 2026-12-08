// The "Kyora Bridge" (Tools/ShortcutsBridge.swift). On the iPad, system settings and other apps
// were reached through a user-made Shortcut. Windows lets Kyora change most settings itself, so
// the common ones are built in (radios through WinRT, dark mode and notifications in the registry,
// battery saver through powercfg); everything else — and any named "shortcut" — is a script the
// user puts in Documents › Kyora › Bridge (PowerShell .ps1, or .cmd/.bat), run with the same
// JSON payload the iPad's bridge shortcut received.
import fs from 'node:fs';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { JarvisPaths } from '../paths';
import { runPowerShell, psQuote, WINRT_AWAIT, isWindows } from '../platform/PowerShell';
import { URLOpener } from './URLOpener';
import { Log } from '../support/log';

const RADIO_KIND: Record<string, string> = { wifi: 'WiFi', bluetooth: 'Bluetooth', cellular: 'MobileBroadband' };

/** Sets one radio (or all of them) on, off or toggled, through Windows.Devices.Radios. */
function radioScript(kinds: string[] | null, value: string): string {
  const filter = kinds ? `| Where-Object { @(${kinds.map(psQuote).join(',')}) -contains $_.Kind.ToString() }` : '';
  return `${WINRT_AWAIT}
[Windows.Devices.Radios.Radio,Windows.System.Devices,ContentType=WindowsRuntime] | Out-Null
[Windows.Devices.Radios.RadioAccessStatus,Windows.System.Devices,ContentType=WindowsRuntime] | Out-Null
[Windows.Devices.Radios.RadioState,Windows.System.Devices,ContentType=WindowsRuntime] | Out-Null
Await ([Windows.Devices.Radios.Radio]::RequestAccessAsync()) ([Windows.Devices.Radios.RadioAccessStatus]) | Out-Null
$radios = @(Await ([Windows.Devices.Radios.Radio]::GetRadiosAsync()) ([System.Collections.Generic.IReadOnlyList[Windows.Devices.Radios.Radio]]) ${filter})
if ($radios.Count -eq 0) { throw 'no radio' }
foreach ($r in $radios) {
  $want = ${psQuote(value)}
  if ($want -eq 'toggle') { $want = if ($r.State.ToString() -eq 'On') { 'Off' } else { 'On' } }
  $state = if ($want -eq 'on' -or $want -eq 'On') { [Windows.Devices.Radios.RadioState]::On } else { [Windows.Devices.Radios.RadioState]::Off }
  $result = Await ($r.SetStateAsync($state)) ([Windows.Devices.Radios.RadioAccessStatus])
  if ($result.ToString() -ne 'Allowed') { throw "radio $($r.Kind): $result" }
}
'ok'`;
}

const DARK_MODE = (value: string) => `
$key = 'HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize'
$light = (Get-ItemProperty -Path $key -Name AppsUseLightTheme -ErrorAction SilentlyContinue).AppsUseLightTheme
$want = ${psQuote(value)}
$dark = if ($want -eq 'toggle') { $light -ne 0 } else { $want -eq 'on' }
$v = if ($dark) { 0 } else { 1 }
Set-ItemProperty -Path $key -Name AppsUseLightTheme -Value $v -Type DWord
Set-ItemProperty -Path $key -Name SystemUsesLightTheme -Value $v -Type DWord
'ok'`;

const NOTIFICATIONS = (value: string) => `
$key = 'HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\PushNotifications'
$enabled = (Get-ItemProperty -Path $key -Name ToastEnabled -ErrorAction SilentlyContinue).ToastEnabled
$want = ${psQuote(value)}
$dnd = if ($want -eq 'toggle') { $enabled -ne 0 } else { $want -eq 'on' }
Set-ItemProperty -Path $key -Name ToastEnabled -Value ([int](-not $dnd)) -Type DWord
'ok'`;

/** Battery saver turns on at the threshold: 100 % switches it on now (on battery), 20 % is the default. */
const BATTERY_SAVER = (value: string) => `
$cur = (powercfg /query SCHEME_CURRENT SUB_ENERGYSAVER ESBATTTHRESHOLD | Select-String 'Current DC Power Setting Index' | ForEach-Object { [Convert]::ToInt32(($_ -split ':')[1].Trim(), 16) })
$want = ${psQuote(value)}
$on = if ($want -eq 'toggle') { $cur -lt 100 } else { $want -eq 'on' }
$t = if ($on) { 100 } else { 20 }
powercfg /setdcvalueindex SCHEME_CURRENT SUB_ENERGYSAVER ESBATTTHRESHOLD $t | Out-Null
powercfg /setactive SCHEME_CURRENT | Out-Null
'ok'`;

const HOTSPOT = (value: string) => `${WINRT_AWAIT}
[Windows.Networking.Connectivity.NetworkInformation,Windows.Networking.Connectivity,ContentType=WindowsRuntime] | Out-Null
[Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager,Windows.Networking.NetworkOperators,ContentType=WindowsRuntime] | Out-Null
[Windows.Networking.NetworkOperators.NetworkOperatorTetheringOperationResult,Windows.Networking.NetworkOperators,ContentType=WindowsRuntime] | Out-Null
$profile = [Windows.Networking.Connectivity.NetworkInformation]::GetInternetConnectionProfile()
$m = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager]::CreateFromConnectionProfile($profile)
$want = ${psQuote(value)}
$on = if ($want -eq 'toggle') { $m.TetheringOperationalState.ToString() -ne 'On' } else { $want -eq 'on' }
$r = if ($on) { Await ($m.StartTetheringAsync()) ([Windows.Networking.NetworkOperators.NetworkOperatorTetheringOperationResult]) } else { Await ($m.StopTetheringAsync()) ([Windows.Networking.NetworkOperators.NetworkOperatorTetheringOperationResult]) }
if ($r.Status.ToString() -ne 'Success') { throw $r.Status }
'ok'`;

/** Settings pages opened when a setting cannot be changed directly. */
const SETTINGS_PAGES: Record<string, string> = {
  wifi: 'ms-settings:network-wifi', bluetooth: 'ms-settings:bluetooth', doNotDisturb: 'ms-settings:notifications',
  darkMode: 'ms-settings:colors', lowPower: 'ms-settings:batterysaver', airplaneMode: 'ms-settings:network-airplanemode',
  hotspot: 'ms-settings:network-mobilehotspot', cellular: 'ms-settings:network-cellular',
};

class ShortcutsBridgeImpl {
  readonly bridgeName = 'Kyora Bridge';

  /** Windows Settings has a page for this setting (opened when the change itself fails). */
  hasSettingsPage(setting: string): boolean { return setting in SETTINGS_PAGES; }

  /** The script for a named shortcut in Documents › Kyora › Bridge, if there is one. */
  scriptFor(name: string): string | null {
    const dir = JarvisPaths.bridge;
    const wanted = name.trim().toLowerCase();
    if (!wanted) return null;
    try {
      for (const f of fs.readdirSync(dir)) {
        const ext = path.extname(f).toLowerCase();
        if (!['.ps1', '.cmd', '.bat', '.lnk', '.exe'].includes(ext)) continue;
        if (path.basename(f, path.extname(f)).toLowerCase() === wanted) return path.join(dir, f);
      }
    } catch { /* no folder */ }
    return null;
  }

  /** Run a named shortcut (a Bridge script), optionally passing text input. */
  async run(name: string, input?: string): Promise<boolean> {
    const script = this.scriptFor(name);
    if (!script || !isWindows) return false;
    const ext = path.extname(script).toLowerCase();
    Log.tools.info(`Bridge: running ${path.basename(script)}`);
    return new Promise((resolve) => {
      const args = ext === '.ps1'
        ? ['powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', script, ...(input != null ? ['-InputText', input] : [])]]
        : ext === '.lnk' ? ['explorer.exe', [script]] : ['cmd.exe', ['/c', script, ...(input != null ? [input] : [])]];
      const p = spawn(args[0] as string, args[1] as string[], { windowsHide: true, cwd: path.dirname(script), env: { ...process.env, KYORA_INPUT: input ?? '' } });
      const t = setTimeout(() => resolve(true), 15_000); // still running: it started
      p.on('error', () => { clearTimeout(t); resolve(false); });
      p.on('exit', (code) => { clearTimeout(t); resolve(code === 0 || ext === '.lnk'); });
    });
  }

  /** Send a structured action to the user's Kyora Bridge script. */
  async bridge(action: string, parameters: Record<string, string>): Promise<boolean> {
    const payload = Object.fromEntries(Object.entries({ ...parameters, action }).sort(([a], [b]) => a.localeCompare(b)));
    return this.run(this.bridgeName, JSON.stringify(payload));
  }

  /** Change a system setting: built in where Windows allows it, else the user's bridge, else the
   *  settings page (still false: the change itself was not made). */
  async setSystemSetting(setting: string, value: string): Promise<boolean> {
    if (isWindows) {
      try {
        let script: string | null = null;
        if (RADIO_KIND[setting]) script = radioScript([RADIO_KIND[setting]], value);
        else if (setting === 'airplaneMode') script = radioScript(null, value === 'toggle' ? 'toggle' : value === 'on' ? 'off' : 'on');
        else if (setting === 'darkMode') script = DARK_MODE(value);
        else if (setting === 'doNotDisturb') script = NOTIFICATIONS(value);
        else if (setting === 'lowPower') script = BATTERY_SAVER(value);
        else if (setting === 'hotspot') script = HOTSPOT(value);
        if (script) {
          await runPowerShell(script, 30_000);
          Log.tools.info(`Setting ${setting} → ${value}`);
          return true;
        }
      } catch (e: any) {
        Log.tools.error(`Setting ${setting}: ${e?.message ?? e}`);
      }
    }
    if (await this.bridge('setting', { setting, value })) return true;
    const page = SETTINGS_PAGES[setting];
    if (page) await URLOpener.open(page);
    return false;
  }
}

export const ShortcutsBridge = new ShortcutsBridgeImpl();
