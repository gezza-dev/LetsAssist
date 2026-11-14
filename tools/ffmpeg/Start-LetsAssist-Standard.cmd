@echo off
setlocal
set "LETSASSIST_VIDEO_CODEC=h264"
set "LETSASSIST_VIDEO_BACKEND=mft"
set "LETSASSIST_VIDEO_DECODER=mft"
start "" /D "%~dp0" "%~dp0LetsAssist.exe"
endlocal
