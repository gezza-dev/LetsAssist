[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$fpc = 'C:\lazarus\fpc\3.2.2\bin\x86_64-win64\fpc.exe'
$binaryRoot = Join-Path $projectRoot 'artifacts\bin'
$unitRoot = Join-Path $projectRoot 'artifacts\units'

if (-not (Test-Path -LiteralPath $fpc -PathType Leaf)) {
    throw "Free Pascal compiler not found: $fpc"
}

New-Item -ItemType Directory -Force -Path $binaryRoot, $unitRoot | Out-Null
& $fpc `
    '-B' `
    '-Mobjfpc' `
    '-Sh' `
    "-Fu$(Join-Path $projectRoot 'src\input')" `
    "-FU$unitRoot" `
    "-FE$binaryRoot" `
    (Join-Path $projectRoot 'tests\CursorProtocolTests.lpr')
if ($LASTEXITCODE -ne 0) {
    throw 'CursorProtocolTests build failed.'
}
& $fpc `
    '-B' `
    '-Mobjfpc' `
    '-Sh' `
    "-Fu$(Join-Path $projectRoot 'src\input')" `
    "-FU$unitRoot" `
    "-FE$binaryRoot" `
    (Join-Path $projectRoot 'tests\InputProtocolTests.lpr')
if ($LASTEXITCODE -ne 0) {
    throw 'InputProtocolTests build failed.'
}
& $fpc `
    '-B' `
    '-Mobjfpc' `
    '-Sh' `
    "-Fu$(Join-Path $projectRoot 'src\input')" `
    "-FU$unitRoot" `
    "-FE$binaryRoot" `
    (Join-Path $projectRoot 'tests\RemoteInputCoordinatesTests.lpr')
if ($LASTEXITCODE -ne 0) {
    throw 'RemoteInputCoordinatesTests build failed.'
}
& $fpc `
    '-B' `
    '-Mobjfpc' `
    '-Sh' `
    "-Fu$(Join-Path $projectRoot 'src\input')" `
    "-Fu$(Join-Path $projectRoot 'src\platform\windows')" `
    "-Fu$(Join-Path $projectRoot 'src\common')" `
    "-Fu$(Join-Path $projectRoot 'src\gui')" `
    "-FU$unitRoot" `
    "-FE$binaryRoot" `
    (Join-Path $projectRoot 'tests\WindowsRemoteInputTests.lpr')
if ($LASTEXITCODE -ne 0) {
    throw 'WindowsRemoteInputTests build failed.'
}
& $fpc `
    '-B' `
    '-Mobjfpc' `
    '-Sh' `
    "-Fu$(Join-Path $projectRoot 'src\input')" `
    "-Fu$(Join-Path $projectRoot 'src\platform\windows')" `
    "-Fu$(Join-Path $projectRoot 'src\common')" `
    "-Fu$(Join-Path $projectRoot 'src\gui')" `
    "-FU$unitRoot" `
    "-FE$binaryRoot" `
    (Join-Path $projectRoot 'tests\WindowsCursorStateTests.lpr')
if ($LASTEXITCODE -ne 0) {
    throw 'WindowsCursorStateTests build failed.'
}
& $fpc `
    '-B' `
    '-Mobjfpc' `
    '-Sh' `
    '-dLCL' `
    '-dLCLwin32' `
    "-Fu$(Join-Path $projectRoot 'src\input')" `
    "-Fu$(Join-Path $projectRoot 'src\platform\windows')" `
    "-Fu$(Join-Path $projectRoot 'src\common')" `
    "-Fu$(Join-Path $projectRoot 'src\gui')" `
    '-FuC:\lazarus\lcl\units\x86_64-win64\win32' `
    '-FuC:\lazarus\lcl\units\x86_64-win64' `
    '-FuC:\lazarus\components\lazutils\lib\x86_64-win64' `
    '-FuC:\lazarus\packager\units\x86_64-win64' `
    "-FU$unitRoot" `
    "-FE$binaryRoot" `
    (Join-Path $projectRoot 'tests\WindowsCursorRenderingTests.lpr')
if ($LASTEXITCODE -ne 0) {
    throw 'WindowsCursorRenderingTests build failed.'
}
& $fpc `
    '-B' `
    '-Mobjfpc' `
    '-Sh' `
    "-Fu$(Join-Path $projectRoot 'src\common')" `
    "-Fu$(Join-Path $projectRoot 'src\platform\windows')" `
    "-Fu$(Join-Path $projectRoot 'src\gui')" `
    "-FU$unitRoot" `
    "-FE$binaryRoot" `
    (Join-Path $projectRoot 'tests\WindowsProcessMetricsTests.lpr')
if ($LASTEXITCODE -ne 0) {
    throw 'WindowsProcessMetricsTests build failed.'
}

& $fpc `
    '-B' `
    '-Mobjfpc' `
    '-Sh' `
    "-Fu$(Join-Path $projectRoot 'src\capture')" `
    "-Fu$(Join-Path $projectRoot 'src\input')" `
    "-Fu$(Join-Path $projectRoot 'src\platform\windows')" `
    "-Fu$(Join-Path $projectRoot 'src\common')" `
    "-Fu$(Join-Path $projectRoot 'src\gui')" `
    "-FU$unitRoot" `
    "-FE$binaryRoot" `
    (Join-Path $projectRoot 'tests\WindowsOverlayTests.lpr')
if ($LASTEXITCODE -ne 0) {
    throw 'WindowsOverlayTests build failed.'
}

Write-Host "Remote input protocol artifacts built in $binaryRoot"

& $fpc '-B' '-Mobjfpc' '-Sh' `
    "-Fu$(Join-Path $projectRoot 'src\capture')" `
    "-Fu$(Join-Path $projectRoot 'src\input')" `
    "-Fu$(Join-Path $projectRoot 'src\platform\windows')" `
    "-Fu$(Join-Path $projectRoot 'src\common')" `
    "-Fu$(Join-Path $projectRoot 'src\gui')" `
    "-FU$unitRoot" "-FE$binaryRoot" `
    (Join-Path $projectRoot 'tests\BannerClickThroughTests.lpr')
if ($LASTEXITCODE -ne 0) { throw 'BannerClickThroughTests build failed.' }

& $fpc `
    '-B' '-Mobjfpc' '-Sh' '-dLCL' '-dLCLwin32' `
    "-Fu$(Join-Path $projectRoot 'src\gui')" `
    "-Fu$(Join-Path $projectRoot 'src\security')" `
    "-Fu$(Join-Path $projectRoot 'src\common')" `
    '-FuC:\lazarus\lcl\units\x86_64-win64\win32' `
    '-FuC:\lazarus\lcl\units\x86_64-win64' `
    '-FuC:\lazarus\components\lazutils\lib\x86_64-win64' `
    '-FuC:\lazarus\packager\units\x86_64-win64' `
    "-FU$unitRoot" "-FE$binaryRoot" `
    (Join-Path $projectRoot 'tests\PasswordEntryTests.lpr')
if ($LASTEXITCODE -ne 0) { throw 'PasswordEntryTests build failed.' }
