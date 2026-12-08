# Kyora — remove. Run by "Kyora 제거.cmd" or from Settings › Apps.
#
# Removes the program, start with Windows, kyora:// links, the uninstall entry, the GPU choices and
# the shortcuts. Asks before deleting the downloaded AI models (kept for a later reinstall unless you
# say so) and, separately, before deleting Documents\Kyora (your conversations, logs, projects, videos).
param(
  [string] $InstallRoot = '',
  [switch] $CI,
  [switch] $RemoveModels,
  [switch] $RemoveData,
  [switch] $Quiet
)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

function Ok([string] $text) { Write-Host "   OK  $text" -ForegroundColor Green }
function Ask([string] $question) {
  if ($CI -or $Quiet) { return $false }
  $answer = Read-Host "$question (y/N)"
  return ($answer -match '^(y|yes|예|네|ㅇ)$')
}

$uninstallKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Kyora'
if (-not $InstallRoot) {
  try { $InstallRoot = (Get-ItemProperty -Path $uninstallKey -Name InstallLocation -ErrorAction Stop).InstallLocation } catch { }
}
if (-not $InstallRoot) { $InstallRoot = Join-Path $env:LOCALAPPDATA 'Programs\Kyora' }
$Root = [System.IO.Path]::GetFullPath($InstallRoot)
$Exe = Join-Path $Root 'runtime\electron\Kyora.exe'

Write-Host ''
Write-Host '  K.Y.O.R.A  -  제거' -ForegroundColor Cyan
Write-Host "  설치 위치: $Root"
if (-not (Test-Path (Join-Path $Root 'kyora-install.json')) -and -not (Test-Path $Exe)) {
  Write-Host '  설치된 쿄라를 찾지 못했습니다. 등록 정보만 정리합니다.' -ForegroundColor Yellow
}
if (-not $CI -and -not $Quiet) {
  $go = Read-Host '  쿄라를 제거할까요? (y/N)'
  if ($go -notmatch '^(y|yes|예|네|ㅇ)$') { Write-Host '  취소했습니다.'; exit 0 }
}
$removeModels = $RemoveModels -or (Ask '  내려받은 AI 엔진과 모델(약 11 GB)도 지울까요? 남겨 두면 다시 설치할 때 내려받지 않습니다.')
$removeData = $RemoveData -or (Ask '  대화 기록·작업물(문서\Kyora)도 지울까요? 되돌릴 수 없습니다.')

# A running Kyora saves and quits first.
$prefix = $Root.TrimEnd('\') + '\'
function Get-KyoraProcesses {
  return @(Get-Process -ErrorAction SilentlyContinue | Where-Object {
    try { $_.Path -and $_.Path.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase) } catch { $false }
  })
}
if ((Get-KyoraProcesses).Count -gt 0) {
  if (Test-Path $Exe) { try { Start-Process -FilePath $Exe -ArgumentList '--quit' | Out-Null } catch { } }
  for ($i = 0; $i -lt 40 -and (Get-KyoraProcesses).Count -gt 0; $i++) { Start-Sleep -Milliseconds 500 }
  Get-KyoraProcesses | Stop-Process -Force -ErrorAction SilentlyContinue
  Start-Sleep -Seconds 1
  Ok '쿄라를 종료했습니다'
}

# Windows registrations (only Kyora's own values).
$run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
Remove-ItemProperty -Path $run -Name 'Kyora' -ErrorAction SilentlyContinue
$approved = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'
Remove-ItemProperty -Path $approved -Name 'Kyora' -ErrorAction SilentlyContinue
foreach ($scheme in @('kyora', 'jarvis')) {
  $key = "HKCU:\Software\Classes\$scheme"
  if (Test-Path $key) {
    $command = (Get-ItemProperty -Path "$key\shell\open\command" -ErrorAction SilentlyContinue).'(default)'
    if (-not $command -or $command -like "*$Root*") { Remove-Item -Recurse -Force $key }
  }
}
$gpuKey = 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences'
if (Test-Path $gpuKey) {
  (Get-Item $gpuKey).Property | Where-Object { $_.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase) } |
    ForEach-Object { Remove-ItemProperty -Path $gpuKey -Name $_ -ErrorAction SilentlyContinue }
}
if (Test-Path $uninstallKey) { Remove-Item -Recurse -Force $uninstallKey }
Ok 'Windows 등록 정보를 지웠습니다'

foreach ($folder in @([Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('Programs'))) {
  if (-not $folder) { continue }
  $link = Join-Path $folder 'Kyora.lnk'
  if (Test-Path $link) { Remove-Item -Force $link }
}
Ok '바로 가기를 지웠습니다'

# The program folder (the models and engines stay when asked to).
Set-Location $env:TEMP
if (Test-Path $Root) {
  $keep = @()
  if (-not $removeModels) { $keep = @('models', 'bin') }
  Get-ChildItem -LiteralPath $Root -Force | Where-Object { $keep -notcontains $_.Name } |
    ForEach-Object { Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue }
  if ($keep.Count -eq 0 -or -not (Get-ChildItem -LiteralPath $Root -Force -ErrorAction SilentlyContinue)) {
    Remove-Item -LiteralPath $Root -Recurse -Force -ErrorAction SilentlyContinue
    Ok '프로그램 폴더를 지웠습니다'
  } else {
    Ok "프로그램을 지웠습니다 (AI 엔진·모델은 $Root 에 남겨 두었습니다)"
  }
}

if ($removeData) {
  $docs = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'Kyora'
  if (Test-Path $docs) { Remove-Item -LiteralPath $docs -Recurse -Force; Ok '대화 기록·작업물을 지웠습니다' }
  $settings = Join-Path $env:APPDATA 'Kyora'
  if (Test-Path $settings) { Remove-Item -LiteralPath $settings -Recurse -Force -ErrorAction SilentlyContinue }
} else {
  Write-Host '   문서\Kyora 의 기록은 그대로 두었습니다. 다시 설치하면 이어서 씁니다.'
}

Write-Host ''
Write-Host '  쿄라를 제거했습니다.' -ForegroundColor Green
exit 0
