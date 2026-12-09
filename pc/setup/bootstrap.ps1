# Kyora — install (or update) and start. Run by "Kyora 시작.cmd" (double-click it).
#
# No administrator rights are needed and nothing outside the user's own profile is changed:
#   %LOCALAPPDATA%\Programs\Kyora   the program (C:\Kyora when the profile path is not plain ASCII,
#                                   because some AI engines cannot open such paths)
#   Documents\Kyora                 everything Kyora records (made by Kyora itself on first start)
#   HKCU                            start with Windows, kyora:// links, the uninstall entry, GPU choice
#   Desktop and Start menu          a Kyora shortcut each
#
# What it does: checks the PC → stops a running Kyora → copies the program → downloads the Electron
# runtime and onnxruntime (pinned versions, SHA-256 checked, resumable) → builds the desktop helper
# from its C# source with Windows' own compiler → registers and makes shortcuts → starts Kyora.
# Kyora then downloads the AI engines and models itself on its first start (shown on the desktop).
#
# Running it again updates Kyora and keeps every record, setting and downloaded model.
param(
  [string] $InstallRoot = '',
  [switch] $CI,
  [switch] $NoLaunch,
  [switch] $NoShortcuts
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$Source = Split-Path -Parent $PSScriptRoot
$Manifest = Get-Content (Join-Path $PSScriptRoot 'manifest.json') -Raw -Encoding UTF8 | ConvertFrom-Json

function Say([string] $text) { Write-Host $text }
function Step([string] $text) { Write-Host ''; Write-Host ">> $text" -ForegroundColor Cyan }
function Ok([string] $text) { Write-Host "   OK  $text" -ForegroundColor Green }
function Warn([string] $text) { Write-Host "   !   $text" -ForegroundColor Yellow }
function Fail([string] $text) { throw $text }

# A program's own messages on stderr are not PowerShell errors: its exit code tells.
function Invoke-Native([string] $file, [string[]] $arguments) {
  $saved = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try { & $file @arguments; return $LASTEXITCODE } finally { $ErrorActionPreference = $saved; $global:LASTEXITCODE = 0 }
}

# Creates a registry key and its missing parents, never touching an existing one (New-Item -Force
# would empty it: the Run key holds the user's other start-up programs).
function Ensure-Key([string] $path) {
  if (Test-Path $path) { return }
  $parent = Split-Path -Parent $path
  if ($parent -and -not (Test-Path $parent)) { Ensure-Key $parent }
  New-Item -Path $path | Out-Null
}

# ---------------------------------------------------------------------------------------------------
# Where Kyora goes
# ---------------------------------------------------------------------------------------------------
function Test-Ascii([string] $s) { return ($s -cmatch '^[\x20-\x7E]*$') }

if (-not $InstallRoot) {
  $InstallRoot = Join-Path $env:LOCALAPPDATA 'Programs\Kyora'
  if (-not (Test-Ascii $InstallRoot)) {
    $previous = Join-Path $env:LOCALAPPDATA 'Programs\Kyora\kyora-install.json'
    if (-not (Test-Path $previous)) { $InstallRoot = Join-Path $env:SystemDrive 'Kyora' }
  }
}
$Root = [System.IO.Path]::GetFullPath($InstallRoot)
$ElectronDir = Join-Path $Root 'runtime\electron'
$Exe = Join-Path $ElectronDir 'Kyora.exe'
$Downloads = Join-Path $Root 'downloads'
$InfoFile = Join-Path $Root 'kyora-install.json'

Write-Host ''
Write-Host '  K.Y.O.R.A  -  PC 설치' -ForegroundColor Cyan
Write-Host "  설치 위치: $Root"

# ---------------------------------------------------------------------------------------------------
# 1. The PC
# ---------------------------------------------------------------------------------------------------
Step '이 PC 확인'
$arch = $env:PROCESSOR_ARCHITEW6432
if (-not $arch) { $arch = $env:PROCESSOR_ARCHITECTURE }
if ($arch -ne 'AMD64') { Fail "Kyora는 64비트(x64) Windows용입니다. 이 PC: $arch" }
$os = [Environment]::OSVersion.Version
if ($os.Major -lt 10 -or $os.Build -lt 17763) { Fail "Windows 10 (1809) 이상이 필요합니다. 이 PC: $($os.ToString())" }
Ok "Windows $($os.Major).$($os.Minor) 빌드 $($os.Build), x64"
if ($os.Build -lt 19041) { Warn 'Windows 10 2004 이상을 권장합니다 (바탕화면 고정·GPU 기능).' }

$drive = New-Object System.IO.DriveInfo ([System.IO.Path]::GetPathRoot($Root))
$freeGB = [math]::Round($drive.AvailableFreeSpace / 1GB, 1)
$neededGB = 15
if (Test-Path (Join-Path $Root 'models')) { $neededGB = 2 }
if ($freeGB -lt $neededGB) { Fail "디스크 여유 공간이 부족합니다: $freeGB GB (필요: 약 $neededGB GB - AI 모델 약 11 GB 포함)" }
Ok "디스크 여유 공간 $freeGB GB"
if ($freeGB -lt 20 -and $neededGB -gt 2) { Warn '여유 공간 20 GB 이상을 권장합니다.' }

$gpu = $null
try {
  $smi = Get-Command nvidia-smi -ErrorAction SilentlyContinue
  if ($smi) { $gpu = (& $smi.Source --query-gpu=name,driver_version,memory.total --format=csv,noheader 2>$null | Select-Object -First 1) }
} catch { }
if ($gpu) { Ok "NVIDIA GPU: $gpu" } else { Warn 'NVIDIA GPU를 찾지 못했습니다. Vulkan 또는 CPU로 동작합니다(느릴 수 있습니다).' }

foreach ($tool in @('curl.exe', 'tar.exe')) {
  if (-not (Test-Path (Join-Path $env:SystemRoot "System32\$tool"))) { Warn "$tool 이 없습니다. 더 느린 방법으로 진행합니다." }
}

foreach ($need in @('app\main.cjs', 'core\kyora-core.exe', 'helper\KyoraDesktop.cs', 'setup\build-helper.ps1')) {
  if (-not (Test-Path (Join-Path $Source $need))) { Fail "설치 파일이 빠져 있습니다: $need (zip 파일을 끝까지 압축 해제했는지 확인해 주세요)" }
}

# ---------------------------------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------------------------------
function Copy-Tree([string] $from, [string] $to, [switch] $Mirror) {
  New-Item -ItemType Directory -Force $to | Out-Null
  $rc = @($from, $to, '/E', '/NFL', '/NDL', '/NJH', '/NJS', '/NP', '/R:3', '/W:1')
  if ($Mirror) { $rc += '/PURGE' }
  $code = Invoke-Native 'robocopy.exe' $rc
  if ($code -ge 8) { Fail "파일 복사 실패 ($from -> $to, robocopy $code)" }
}

# .NET directly, not Get-FileHash: that lives in a script module, which Windows PowerShell fails to load
# when it inherits PowerShell 7's module path (setup started from a PowerShell 7 window).
function Get-Sha256([string] $file) {
  $stream = [System.IO.File]::OpenRead($file)
  try {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { return ([System.BitConverter]::ToString($sha.ComputeHash($stream)) -replace '-', '').ToLowerInvariant() } finally { $sha.Dispose() }
  } finally { $stream.Dispose() }
}

# A pinned file from the manifest: resumable download, tried on each URL in turn, kept only if its
# SHA-256 matches.
function Get-Verified($entry, [string] $file) {
  if ((Test-Path $file) -and ((Get-Item $file).Length -eq $entry.size) -and ((Get-Sha256 $file) -eq $entry.sha256)) { return }
  New-Item -ItemType Directory -Force (Split-Path -Parent $file) | Out-Null
  $part = "$file.part"
  $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
  $name = Split-Path -Leaf $file
  foreach ($url in $entry.urls) {
    for ($attempt = 1; $attempt -le 3; $attempt++) {
      Say "   ..  $name ($([math]::Round($entry.size / 1MB)) MB) - $(([Uri]$url).Host)"
      if (Test-Path $curl) {
        $curlArgs = @('-L', '--fail', '--retry', '3', '--retry-delay', '2', '--connect-timeout', '20', '-C', '-', '-o', $part, $url)
        if ($CI) { $curlArgs = @('-sS') + $curlArgs } else { $curlArgs = @('--progress-bar') + $curlArgs }
        Invoke-Native $curl $curlArgs | Out-Null
      } else {
        try { (New-Object System.Net.WebClient).DownloadFile($url, $part) } catch { Warn $_.Exception.Message }
      }
      if (Test-Path $part) {
        $length = (Get-Item $part).Length
        if ($length -eq $entry.size) {
          if ((Get-Sha256 $part) -eq $entry.sha256) { Move-Item -Force $part $file; return }
          Warn "$name 의 내용이 맞지 않아 처음부터 다시 받습니다."
          Remove-Item -Force $part
        } elseif ($length -gt $entry.size) {
          Remove-Item -Force $part
        }
      }
      Start-Sleep -Seconds ([math]::Min(10, 2 * $attempt))
    }
  }
  Fail "$name 을(를) 내려받지 못했습니다. 인터넷 연결을 확인하고 다시 실행해 주세요."
}

function Expand-Into([string] $archive, [string] $to) {
  New-Item -ItemType Directory -Force $to | Out-Null
  $tar = Join-Path $env:SystemRoot 'System32\tar.exe'
  if (Test-Path $tar) {
    $code = Invoke-Native $tar @('-xf', $archive, '-C', $to)
    if ($code -ne 0) { Fail "압축 해제 실패: $archive (tar $code)" }
  } elseif ($archive -like '*.zip') {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::ExtractToDirectory($archive, $to)
  } else {
    Fail "tar.exe 가 없어 $archive 을(를) 풀 수 없습니다 (Windows 10 1803 이상 필요)."
  }
}

function Read-Info {
  if (Test-Path $InfoFile) { try { return Get-Content $InfoFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { } }
  return $null
}

# ---------------------------------------------------------------------------------------------------
# 2. A running Kyora steps aside (it saves everything first)
# ---------------------------------------------------------------------------------------------------
function Get-KyoraProcesses {
  $prefix = $Root.TrimEnd('\') + '\'
  return @(Get-Process -ErrorAction SilentlyContinue | Where-Object {
    try { $_.Path -and $_.Path.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase) } catch { $false }
  })
}

$running = Get-KyoraProcesses
if ($running.Count -gt 0) {
  Step '실행 중인 쿄라를 종료합니다 (기록을 먼저 저장합니다)'
  if (Test-Path $Exe) { try { Start-Process -FilePath $Exe -ArgumentList '--quit' | Out-Null } catch { } }
  for ($i = 0; $i -lt 40 -and (Get-KyoraProcesses).Count -gt 0; $i++) { Start-Sleep -Milliseconds 500 }
  $left = Get-KyoraProcesses
  if ($left.Count -gt 0) { $left | Stop-Process -Force -ErrorAction SilentlyContinue; Start-Sleep -Seconds 1 }
  Ok '종료했습니다'
}

# ---------------------------------------------------------------------------------------------------
# 3. The program files
# ---------------------------------------------------------------------------------------------------
$appVersion = (Get-Content (Join-Path $Source 'app\package.json') -Raw -Encoding UTF8 | ConvertFrom-Json).version
$previous = Read-Info
if ($previous) { Step "쿄라 업데이트 ($($previous.version) → $appVersion) - 기록·설정·모델은 그대로 둡니다" } else { Step "쿄라 $appVersion 설치" }

New-Item -ItemType Directory -Force $Root | Out-Null
Copy-Tree (Join-Path $Source 'core') (Join-Path $Root 'core') -Mirror
Copy-Tree (Join-Path $Source 'setup') (Join-Path $Root 'setup') -Mirror
New-Item -ItemType Directory -Force (Join-Path $Root 'helper') | Out-Null
Copy-Item -Force (Join-Path $Source 'helper\KyoraDesktop.cs') (Join-Path $Root 'helper\KyoraDesktop.cs')
foreach ($doc in @('설치·사용 안내.txt', 'LICENSES.txt')) {
  $d = Join-Path $Source $doc
  if (Test-Path $d) { Copy-Item -Force $d (Join-Path $Root $doc) }
}
Ok '코어(kyora-core)와 설치 도구를 복사했습니다'

# ---------------------------------------------------------------------------------------------------
# 4. The Electron runtime (Kyora.exe)
# ---------------------------------------------------------------------------------------------------
$electron = $Manifest.bootstrap.electron
$versionFile = Join-Path $ElectronDir 'version'
$haveElectron = (Test-Path $Exe) -and (Test-Path $versionFile) -and ((Get-Content $versionFile -Raw).Trim() -eq $electron.version)
if (-not $haveElectron) {
  Step "실행 환경 Electron $($electron.version) 내려받기"
  $zip = Join-Path $Downloads $electron.file
  Get-Verified $electron $zip
  $fresh = Join-Path $Root 'runtime\electron.new'
  if (Test-Path $fresh) { Remove-Item -Recurse -Force $fresh }
  Expand-Into $zip $fresh
  Rename-Item (Join-Path $fresh 'electron.exe') 'Kyora.exe'
  $defaultApp = Join-Path $fresh 'resources\default_app.asar'
  if (Test-Path $defaultApp) { Remove-Item -Force $defaultApp }
  # Kyora's own files under resources\ move over from an older runtime.
  if (Test-Path $ElectronDir) {
    foreach ($keep in @('resources\app', 'resources\node_modules')) {
      $old = Join-Path $ElectronDir $keep
      if (Test-Path $old) { Move-Item $old (Join-Path $fresh $keep) }
    }
    Remove-Item -Recurse -Force $ElectronDir
  }
  Move-Item $fresh $ElectronDir
  Remove-Item -Force $zip -ErrorAction SilentlyContinue
  Ok "Electron $($electron.version)"
} else {
  Ok "Electron $($electron.version) (이미 있음)"
}

Copy-Tree (Join-Path $Source 'app') (Join-Path $ElectronDir 'resources\app') -Mirror
Ok '쿄라 앱 파일을 복사했습니다'

# ---------------------------------------------------------------------------------------------------
# 5. onnxruntime for the English voice (Kokoro): Windows x64 files only
# ---------------------------------------------------------------------------------------------------
$modules = Join-Path $ElectronDir 'resources\node_modules'
foreach ($property in $Manifest.bootstrap.npm.PSObject.Properties) {
  $pkg = $property.Name
  $entry = $property.Value
  $target = Join-Path $modules $pkg
  $installed = $null
  $pj = Join-Path $target 'package.json'
  if (Test-Path $pj) { try { $installed = (Get-Content $pj -Raw -Encoding UTF8 | ConvertFrom-Json).version } catch { } }
  if ($installed -eq $entry.version) { Ok "$pkg $($entry.version) (이미 있음)"; continue }
  Step "$pkg $($entry.version) 내려받기"
  $tgz = Join-Path $Downloads "$pkg-$($entry.version).tgz"
  Get-Verified $entry $tgz
  $unpack = Join-Path $Downloads "$pkg-unpack"
  if (Test-Path $unpack) { Remove-Item -Recurse -Force $unpack }
  Expand-Into $tgz $unpack
  if (Test-Path $target) { Remove-Item -Recurse -Force $target }
  New-Item -ItemType Directory -Force $modules | Out-Null
  Move-Item (Join-Path $unpack 'package') $target
  Remove-Item -Recurse -Force $unpack
  Remove-Item -Force $tgz -ErrorAction SilentlyContinue
  # Only this PC's binaries are kept (the package carries every platform's).
  $napi = Join-Path $target 'bin\napi-v6'
  if (Test-Path $napi) {
    Get-ChildItem $napi -Directory | Where-Object { $_.Name -ne 'win32' } | Remove-Item -Recurse -Force
    $win = Join-Path $napi 'win32'
    if (Test-Path $win) { Get-ChildItem $win -Directory | Where-Object { $_.Name -ne 'x64' } | Remove-Item -Recurse -Force }
  }
  Ok "$pkg $($entry.version)"
}

# ---------------------------------------------------------------------------------------------------
# 6. The desktop helper, built here from its source
# ---------------------------------------------------------------------------------------------------
Step '바탕화면 도우미(KyoraDesktop) 만들기 - Windows 내장 C# 컴파일러 사용'
& (Join-Path $PSScriptRoot 'build-helper.ps1') -Source (Join-Path $Root 'helper\KyoraDesktop.cs') -Output (Join-Path $Root 'helper\KyoraDesktop.exe')
Ok 'KyoraDesktop.exe'

# ---------------------------------------------------------------------------------------------------
# 7. Windows: start with Windows, kyora:// links, uninstall entry, GPU, shortcuts
# ---------------------------------------------------------------------------------------------------
Step 'Windows에 등록 (자동 실행 · 바로 가기 · 링크)'
$run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
Ensure-Key $run
Set-ItemProperty -Path $run -Name 'Kyora' -Value "`"$Exe`" --autostart"
Ok 'Windows를 켜면 자동으로 시작합니다'

foreach ($scheme in @('kyora', 'jarvis')) {
  $key = "HKCU:\Software\Classes\$scheme"
  Ensure-Key "$key\shell\open\command"
  Set-ItemProperty -Path $key -Name '(default)' -Value "URL:Kyora ($scheme)"
  Set-ItemProperty -Path $key -Name 'URL Protocol' -Value ''
  Ensure-Key "$key\DefaultIcon"
  Set-ItemProperty -Path "$key\DefaultIcon" -Name '(default)' -Value "`"$Exe`",0"
  Set-ItemProperty -Path "$key\shell\open\command" -Name '(default)' -Value "`"$Exe`" `"%1`""
}
Ok 'kyora:// 링크'

# The fast GPU of a laptop with two (NVIDIA Optimus) for Kyora and its engines.
$gpuKey = 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences'
Ensure-Key $gpuKey
$gpuExes = @($Exe,
  (Join-Path $Root 'bin\llama\cuda12\llama-server.exe'), (Join-Path $Root 'bin\llama\vulkan\llama-server.exe'),
  (Join-Path $Root 'bin\whisper\cuda\whisper-server.exe'), (Join-Path $Root 'bin\ffmpeg\ffmpeg.exe'))
foreach ($e in $gpuExes) { Set-ItemProperty -Path $gpuKey -Name $e -Value 'GpuPreference=2;' }
Ok '고성능 GPU 사용'

$uninstallKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Kyora'
Ensure-Key $uninstallKey
$uninstaller = Join-Path $Root 'setup\uninstall.ps1'
$ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$values = @{
  'DisplayName' = 'Kyora'; 'DisplayVersion' = $appVersion; 'Publisher' = 'Kyora'; 'DisplayIcon' = "`"$Exe`",0"
  'InstallLocation' = $Root; 'UninstallString' = "`"$ps`" -NoProfile -ExecutionPolicy Bypass -File `"$uninstaller`""
  'Comments' = 'K.Y.O.R.A - local desktop AI'
}
foreach ($k in $values.Keys) { Set-ItemProperty -Path $uninstallKey -Name $k -Value $values[$k] }
Set-ItemProperty -Path $uninstallKey -Name 'NoModify' -Value 1 -Type DWord
Set-ItemProperty -Path $uninstallKey -Name 'NoRepair' -Value 1 -Type DWord
Ok '설정 > 앱 목록에 제거 항목'

if (-not $NoShortcuts) {
  $shell = New-Object -ComObject WScript.Shell
  foreach ($folder in @([Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('Programs'))) {
    if (-not $folder) { continue }
    $link = $shell.CreateShortcut((Join-Path $folder 'Kyora.lnk'))
    $link.TargetPath = $Exe
    $link.WorkingDirectory = $Root
    $link.IconLocation = "$Exe,0"
    $link.Description = 'K.Y.O.R.A'
    $link.Save()
  }
  Ok '바탕화면·시작 메뉴 바로 가기'
}

# ---------------------------------------------------------------------------------------------------
# 8. Done: record what is installed, clear "downloaded from the internet", start Kyora
# ---------------------------------------------------------------------------------------------------
$info = [ordered]@{
  version     = $appVersion
  electron    = $electron.version
  onnxruntime = $Manifest.bootstrap.npm.'onnxruntime-node'.version
  installedAt = (Get-Date).ToString('o')
  source      = $Source
  ci          = [bool] $CI
}
[System.IO.File]::WriteAllText($InfoFile, ($info | ConvertTo-Json), (New-Object System.Text.UTF8Encoding $false))
Get-ChildItem -LiteralPath $Root -Recurse -File -ErrorAction SilentlyContinue | Unblock-File -ErrorAction SilentlyContinue
if (Test-Path $Downloads) { Remove-Item -Recurse -Force $Downloads -ErrorAction SilentlyContinue }

Write-Host ''
Write-Host '  설치를 마쳤습니다.' -ForegroundColor Green
if (-not $previous) {
  Write-Host '  쿄라가 바탕화면에서 시작되고, 처음 한 번 AI 엔진과 모델(약 11 GB)을 내려받습니다.'
  Write-Host '  내려받는 동안에도 쿄라를 쓸 수 있습니다. 끝나면 인터넷 없이 동작합니다.'
}
Write-Host '  입력창: Ctrl+Alt+K   ·   앞으로 가져오기: Ctrl+Alt+Space   ·   제거: "Kyora 제거.cmd" 또는 설정 > 앱'

if (-not $NoLaunch -and -not $CI) {
  Start-Process -FilePath $Exe -WorkingDirectory $Root
  Start-Sleep -Seconds 6
}
exit 0
