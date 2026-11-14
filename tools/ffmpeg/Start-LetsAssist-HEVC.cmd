@echo off
setlocal
set "LETSASSIST_VIDEO_CODEC=hevc"
set "LETSASSIST_VIDEO_BACKEND=ffmpeg-qsv"
set "LETSASSIST_VIDEO_DECODER=ffmpeg"
start "" /D "%~dp0" "%~dp0LetsAssist.exe"
endlocal
