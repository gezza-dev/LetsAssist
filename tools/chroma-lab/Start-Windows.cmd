@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Capture.ps1"
if errorlevel 1 echo Experiment failed. Read the error above.
pause
