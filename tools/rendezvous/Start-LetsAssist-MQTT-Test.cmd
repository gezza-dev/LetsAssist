@echo off
setlocal
rem Diagnostic override for this process only; proxy settings are unchanged.
set "LETSASSIST_RENDEZVOUS_NOSTR_DISABLED=1"
if not exist "%~dp0LetsAssist.exe" (
  echo Extract the full preview ZIP before using this test launcher.
  pause
  exit /b 1
)
start "" "%~dp0LetsAssist.exe"
endlocal
