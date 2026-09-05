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
& "$PSScriptRoot\build-capture-abi.cmd"
if ($LASTEXITCODE -ne 0) {
    throw 'Capture C ABI build failed.'
}
& $fpc `
    '-B' `
    '-Mobjfpc' `
    '-Sh' `
    "-Fu$(Join-Path $projectRoot 'src\capture')" `
    "-Fu$(Join-Path $projectRoot 'src\common')" `
    "-Fu$(Join-Path $projectRoot 'src\platform\windows')" `
    "-FU$unitRoot" `
    "-FE$binaryRoot" `
    (Join-Path $projectRoot 'tests\ScreenCaptureTests.lpr')
if ($LASTEXITCODE -ne 0) {
    throw 'ScreenCaptureTests build failed.'
}
& $fpc `
    '-B' `
    '-Mobjfpc' `
    '-Sh' `
    "-Fu$(Join-Path $projectRoot 'src\capture')" `
    "-Fu$(Join-Path $projectRoot 'src\common')" `
    "-Fu$(Join-Path $projectRoot 'src\platform\windows')" `
    "-FU$unitRoot" `
    "-FE$binaryRoot" `
    (Join-Path $projectRoot 'tests\CaptureWorkerTests.lpr')
if ($LASTEXITCODE -ne 0) {
    throw 'CaptureWorkerTests build failed.'
}

& $fpc '-B' '-Mobjfpc' '-Sh' `
    "-Fu$(Join-Path $projectRoot 'src\capture')" `
    "-Fu$(Join-Path $projectRoot 'src\platform\windows')" `
    "-FU$unitRoot" "-FE$binaryRoot" `
    (Join-Path $projectRoot 'tests\CaptureActivityTests.lpr')
if ($LASTEXITCODE -ne 0) { throw 'CaptureActivityTests build failed.' }
Write-Host "Screen capture artifacts built in $binaryRoot"
