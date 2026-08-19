@echo off
setlocal
set "TASK_ROOT=%~dp0.."
set "VSDEVCMD=C:\PROGRA~2\Microsoft Visual Studio\2022\BuildTools\Common7\Tools\VsDevCmd.bat"
set "MSQUIC_ROOT=%TASK_ROOT%\artifacts\deps\msquic-2.5.8\package\build\native"
set "OUTPUT=%TASK_ROOT%\artifacts\bin\LetsAssistMsQuicCAbi.exe"

if not exist "%VSDEVCMD%" (
  echo Visual Studio Build Tools environment not found: %VSDEVCMD% 1>&2
  exit /b 1
)
if not exist "%MSQUIC_ROOT%\include\msquic.h" (
  echo MsQuic headers not found. Run scripts\fetch-msquic.ps1 first. 1>&2
  exit /b 1
)

call "%VSDEVCMD%" -arch=x64 -host_arch=x64 >nul
if errorlevel 1 exit /b %errorlevel%

cl /nologo /W4 /WX /std:c11 ^
  /I"%MSQUIC_ROOT%\include" ^
  /Fo:"%TASK_ROOT%\artifacts\units\letsassist_msquic_abi.obj" ^
  "%TASK_ROOT%\native\letsassist_msquic_abi.c" ^
  /Fe:"%OUTPUT%" ^
  /link /LIBPATH:"%MSQUIC_ROOT%\lib\x64" msquic.lib
if errorlevel 1 exit /b %errorlevel%

echo C ABI artifact built: %OUTPUT%
endlocal
