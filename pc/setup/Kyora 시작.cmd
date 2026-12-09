@echo off
rem Kyora: install or update, then start. The work is done by setup\bootstrap.ps1
rem (no administrator rights needed; everything stays in your own user profile).
setlocal
cd /d "%~dp0"
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup\bootstrap.ps1" %*
set "KYORA_RC=%errorlevel%"
if not "%KYORA_RC%"=="0" (
  echo.
  echo Kyora setup did not finish - see the messages above.
  pause
)
endlocal & exit /b %KYORA_RC%
