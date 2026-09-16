@echo off
setlocal
set "LETSASSIST_HTTP_PROXY="
if not exist "%~dp0LetsAssist.exe" (
  echo Extract the release ZIP and place this launcher beside LetsAssist.exe.
  pause
  exit /b 1
)
start "" "%~dp0LetsAssist.exe"
endlocal
