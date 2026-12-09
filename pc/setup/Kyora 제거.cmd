@echo off
rem Kyora: remove. Asks before deleting the downloaded AI models and, separately, your records.
setlocal
rem Windows PowerShell builds its own module path: one inherited from a PowerShell 7 window
rem would make it load PowerShell 7 modules it cannot use.
set "PSModulePath="
set "KYORA_UNINSTALL=%LOCALAPPDATA%\Programs\Kyora\setup\uninstall.ps1"
for /f "tokens=2,*" %%a in ('reg query "HKCU\Software\Microsoft\Windows\CurrentVersion\Uninstall\Kyora" /v InstallLocation 2^>nul ^| find "InstallLocation"') do set "KYORA_UNINSTALL=%%b\setup\uninstall.ps1"
if not exist "%KYORA_UNINSTALL%" set "KYORA_UNINSTALL=%~dp0setup\uninstall.ps1"
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%KYORA_UNINSTALL%" %*
pause
endlocal
