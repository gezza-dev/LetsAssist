@echo off
setlocal

set "PROJECT_ROOT=%~dp0.."
set "OUTPUT_DIR=%PROJECT_ROOT%\artifacts\bin"
set "VSDEVCMD=C:\PROGRA~2\Microsoft Visual Studio\2022\BuildTools\Common7\Tools\VsDevCmd.bat"

if not exist "%VSDEVCMD%" (
  echo Visual Studio developer command file not found: %VSDEVCMD% 1>&2
  exit /b 1
)

if not exist "%OUTPUT_DIR%" mkdir "%OUTPUT_DIR%"

call "%VSDEVCMD%" -arch=x64 -host_arch=x64 >nul
if errorlevel 1 exit /b 1

cl /nologo /W4 /WX /std:c11 /DWIN32_LEAN_AND_MEAN ^
  "%PROJECT_ROOT%\native\letsassist_media_foundation_abi.c" ^
  /Fe:"%OUTPUT_DIR%\LetsAssistMediaFoundationCAbi.exe" ^
  ole32.lib mfplat.lib mf.lib mfuuid.lib wmcodecdspuuid.lib
if errorlevel 1 exit /b 1

echo Media Foundation C ABI artifact built: %OUTPUT_DIR%\LetsAssistMediaFoundationCAbi.exe
