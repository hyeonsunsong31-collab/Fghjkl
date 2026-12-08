// Windows' privacy switches for the microphone and the camera, as they apply to a desktop app
// (the iPad's AVCaptureDevice / AVAudioSession authorization status). Electron's reading first, then
// the consent store itself: the device-wide switch (HKLM), the user's switch (HKCU) and "let desktop
// apps access …" (HKCU …\NonPackaged). Any "Deny" among them blocks Kyora.
import * as electron from 'electron';
import { runPowerShell, isWindows } from './PowerShell';

export type PrivacyAccess = 'granted' | 'denied' | 'unknown';

export async function privacyAccess(kind: 'microphone' | 'camera'): Promise<PrivacyAccess> {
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
