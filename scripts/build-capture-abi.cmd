@echo off
setlocal
set "TASK_ROOT=%~dp0.."
set "VSDEVCMD=C:\PROGRA~2\Microsoft Visual Studio\2022\BuildTools\Common7\Tools\VsDevCmd.bat"
set "OUTPUT=%TASK_ROOT%\artifacts\bin\LetsAssistCaptureCAbi.exe"

if not exist "%VSDEVCMD%" (
  echo Visual Studio Build Tools environment not found: %VSDEVCMD% 1>&2
  exit /b 1
)

call "%VSDEVCMD%" -arch=x64 -host_arch=x64 >nul
if errorlevel 1 exit /b %errorlevel%

cl /nologo /W4 /WX /std:c11 ^
  /Fo:"%TASK_ROOT%\artifacts\units\letsassist_capture_abi.obj" ^
  "%TASK_ROOT%\native\letsassist_capture_abi.c" ^
  /Fe:"%OUTPUT%"
if errorlevel 1 exit /b %errorlevel%

echo Capture C ABI artifact built: %OUTPUT%
endlocal
