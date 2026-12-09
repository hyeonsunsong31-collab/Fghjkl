# Builds KyoraDesktop.exe (Kyora's desktop helper) from its source, KyoraDesktop.cs, with the C#
# compiler that comes with Windows (.NET Framework 4.x). Nothing is downloaded: the helper is made on
# this PC from source you can read. Used by the installer (bootstrap.ps1) and by CI.
#
#   powershell -ExecutionPolicy Bypass -File build-helper.ps1 -Source KyoraDesktop.cs -Output helper\KyoraDesktop.exe
param(
  [Parameter(Mandatory = $true)] [string] $Source,
  [Parameter(Mandatory = $true)] [string] $Output,
  [switch] $Force
)
$ErrorActionPreference = 'Stop'

$framework = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319'
$csc = Join-Path $framework 'csc.exe'
if (-not (Test-Path $csc)) { throw "The C# compiler of .NET Framework 4 was not found ($csc). Turn on .NET Framework 4.8 in 'Windows features'." }

# Reference assemblies: the framework folder, its WPF folder, or the global assembly cache.
function Find-Reference([string] $name) {
  $candidates = @(
    (Join-Path $framework "$name.dll"),
    (Join-Path $framework "WPF\$name.dll")
  )
  $gac = Join-Path $env:WINDIR "Microsoft.NET\assembly\GAC_MSIL\$name"
  if (Test-Path $gac) {
    $candidates += Get-ChildItem $gac -Directory | Sort-Object Name -Descending | ForEach-Object { Join-Path $_.FullName "$name.dll" }
  }
  foreach ($c in $candidates) { if (Test-Path $c) { return $c } }
  throw "Windows component $name.dll was not found (needed to build Kyora's desktop helper)."
}

$source = (Resolve-Path $Source).Path
# .NET directly (Get-FileHash is in a script module that may not load; see bootstrap.ps1).
$stream = [System.IO.File]::OpenRead($source)
try { $sha = [System.Security.Cryptography.SHA256]::Create(); $hash = [System.BitConverter]::ToString($sha.ComputeHash($stream)) -replace '-', ''; $sha.Dispose() } finally { $stream.Dispose() }
$stamp = "$Output.sha256"
if (-not $Force -and (Test-Path $Output) -and (Test-Path $stamp) -and ((Get-Content $stamp -Raw).Trim() -eq $hash)) {
  Write-Host "KyoraDesktop.exe is up to date."
  exit 0
}

$names = 'System', 'System.Core', 'System.Web.Extensions', 'System.Management', 'System.Windows.Forms',
         'System.Speech', 'UIAutomationClient', 'UIAutomationTypes', 'WindowsBase'
$refs = $names | ForEach-Object { '/reference:' + (Find-Reference $_) }

New-Item -ItemType Directory -Force (Split-Path -Parent ([System.IO.Path]::GetFullPath($Output))) | Out-Null
$arguments = @('/nologo', '/target:winexe', '/platform:x64', '/optimize+', '/codepage:65001', '/utf8output',
               "/out:$Output") + $refs + @($source)
& $csc @arguments
if ($LASTEXITCODE -ne 0) { throw "The desktop helper did not compile (csc exited $LASTEXITCODE)." }
Set-Content -Path $stamp -Value $hash -Encoding ascii
Write-Host "Built $Output"
