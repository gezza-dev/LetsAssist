@echo off
setlocal
set "LETSASSIST_VIDEO_CODEC=auto"
set "LETSASSIST_VIDEO_BACKEND=auto"
set "LETSASSIST_VIDEO_DECODER=auto"
start "" /D "%~dp0" "%~dp0LetsAssist.exe"
endlocal
