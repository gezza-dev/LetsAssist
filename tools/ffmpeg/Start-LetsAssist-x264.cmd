@echo off
setlocal
set "LETSASSIST_VIDEO_CODEC=h264"
set "LETSASSIST_VIDEO_BACKEND=ffmpeg-x264"
set "LETSASSIST_VIDEO_DECODER=ffmpeg"
start "" /D "%~dp0" "%~dp0LetsAssist.exe"
endlocal
