@echo off
setlocal
set "LETSASSIST_VIDEO_CODEC="
set "LETSASSIST_VIDEO_BACKEND="
set "LETSASSIST_VIDEO_DECODER="
start "" /D "%~dp0" "%~dp0LetsAssist.exe"
endlocal
