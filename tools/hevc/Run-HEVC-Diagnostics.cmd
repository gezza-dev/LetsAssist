@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Run-HEVC-Diagnostics.ps1" -DynamicOnly
pause
