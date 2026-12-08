// Runs short Windows PowerShell scripts (radios, registry, Start menu apps, brightness): the
// script travels base64-encoded (UTF-16LE), so no quoting can break it, and prints UTF-8.
import { spawn } from 'node:child_process';

export class PowerShellError extends Error {
  constructor(message: string, readonly code: number | null, readonly stderr: string) { super(message); }
}

export const isWindows = process.platform === 'win32';

/** Single quotes for a PowerShell string literal. */
export function psQuote(s: string): string { return `'${s.replaceAll("'", "''")}'`; }

/** Runs `script` and returns its standard output (trimmed). Rejects off Windows or on failure. */
export function runPowerShell(script: string, timeoutMs = 20_000): Promise<string> {
  if (!isWindows) return Promise.reject(new PowerShellError('PowerShell is only available on Windows', null, ''));
  const full = `$ErrorActionPreference='Stop';$ProgressPreference='SilentlyContinue';[Console]::OutputEncoding=[System.Text.Encoding]::UTF8;\n${script}`;
  const encoded = Buffer.from(full, 'utf16le').toString('base64');
  return new Promise((resolve, reject) => {
    const p = spawn('powershell.exe', ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', encoded], { windowsHide: true });
    let out = '';
    let err = '';
    p.stdout.on('data', (d) => { out += d.toString('utf8'); });
    p.stderr.on('data', (d) => { err += d.toString('utf8'); });
    const t = setTimeout(() => { p.kill(); reject(new PowerShellError('PowerShell timed out', null, err)); }, timeoutMs);
    p.on('error', (e) => { clearTimeout(t); reject(new PowerShellError(e.message, null, err)); });
    p.on('close', (code) => {
      clearTimeout(t);
      if (code === 0) resolve(out.trim());
      else reject(new PowerShellError(err.trim().split(/\r?\n/)[0] || `PowerShell exited with ${code}`, code, err));
    });
  });
}

/** WinRT async helpers for Windows PowerShell 5.1 (radios, tethering). */
export const WINRT_AWAIT = `
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$asTaskGeneric = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation\`1' })[0]
function Await($op, $type) { $t = $asTaskGeneric.MakeGenericMethod($type).Invoke($null, @($op)); $t.Wait(-1) | Out-Null; $t.Result }
`;
