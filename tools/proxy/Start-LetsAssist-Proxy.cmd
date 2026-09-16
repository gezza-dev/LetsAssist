@echo off
setlocal
rem This setting is inherited only by the new LetsAssist process.
set "LETSASSIST_HTTP_PROXY=http://192.168.178.3:3128"
if not exist "%~dp0LetsAssist.exe" (
  echo Extract the release ZIP and place this launcher beside LetsAssist.exe.
  pause
  exit /b 1
)
start "" "%~dp0LetsAssist.exe"
endlocal
