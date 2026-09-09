@echo off
setlocal
set "LETSASSIST_VIDEO_BACKEND=ffmpeg-qsv"
start "" /D "%~dp0" "%~dp0LetsAssist.exe"
endlocal
