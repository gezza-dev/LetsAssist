@echo off
setlocal
set "TASK_ROOT=%~dp0.."
set "VSDEVCMD=C:\PROGRA~2\Microsoft Visual Studio\2022\BuildTools\Common7\Tools\VsDevCmd.bat"
set "CRYPTO_ROOT=%TASK_ROOT%\native\crypto"
set "OUTPUT=%TASK_ROOT%\artifacts\bin\LetsAssistCryptoCAbiTest.exe"

if not exist "%VSDEVCMD%" (
  echo Visual Studio Build Tools environment not found: %VSDEVCMD% 1>&2
  exit /b 1
)
if not exist "%CRYPTO_ROOT%\target\release\letsassist_crypto.dll.lib" (
  echo Crypto import library not found. Run scripts\build-crypto.ps1 first. 1>&2
  exit /b 1
)

call "%VSDEVCMD%" -arch=x64 -host_arch=x64 >nul
if errorlevel 1 exit /b %errorlevel%

cl /nologo /W4 /WX /std:c11 ^
  /I"%CRYPTO_ROOT%\include" ^
  /Fo:"%TASK_ROOT%\artifacts\units\letsassist_crypto_abi_test.obj" ^
  "%CRYPTO_ROOT%\tests\crypto_abi_test.c" ^
  /Fe:"%OUTPUT%" ^
  /link /LIBPATH:"%CRYPTO_ROOT%\target\release" letsassist_crypto.dll.lib
if errorlevel 1 exit /b %errorlevel%

echo Crypto C ABI test built: %OUTPUT%
endlocal
