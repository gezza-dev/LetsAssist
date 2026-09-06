[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$fpc = 'C:\lazarus\fpc\3.2.2\bin\x86_64-win64\fpc.exe'
$binaryRoot = Join-Path $projectRoot 'artifacts\bin'
$unitRoot = Join-Path $projectRoot 'artifacts\units'
$commonUnits = Join-Path $projectRoot 'src\common'
$protocolUnits = Join-Path $projectRoot 'src\protocol'
$securityUnits = Join-Path $projectRoot 'src\security'
$sessionUnits = Join-Path $projectRoot 'src\session'

if (-not (Test-Path -LiteralPath $fpc -PathType Leaf)) {
    throw "Free Pascal compiler not found: $fpc"
}

New-Item -ItemType Directory -Force -Path $binaryRoot, $unitRoot | Out-Null
& "$PSScriptRoot\build-video-abi.cmd"
if ($LASTEXITCODE -ne 0) {
    throw 'Media Foundation C ABI build failed.'
}
& $fpc `
    '-B' `
    '-Mobjfpc' `
    '-Sh' `
    "-Fu$(Join-Path $projectRoot 'src\video')" `
    "-FU$unitRoot" `
    "-FE$binaryRoot" `
    (Join-Path $projectRoot 'tests\LatestVideoFrameTests.lpr')
if ($LASTEXITCODE -ne 0) {
    throw 'LatestVideoFrameTests build failed.'
}
& $fpc `
    '-B' `
    '-Mobjfpc' `
    '-Sh' `
    "-Fu$(Join-Path $projectRoot 'src\capture')" `
    "-Fu$(Join-Path $projectRoot 'src\video')" `
    "-Fu$commonUnits" `
    "-Fu$protocolUnits" `
    "-Fu$securityUnits" `
    "-Fu$sessionUnits" `
    "-FU$unitRoot" `
    "-FE$binaryRoot" `
    (Join-Path $projectRoot 'tests\VideoEncodingTests.lpr')
if ($LASTEXITCODE -ne 0) {
    throw 'VideoEncodingTests build failed.'
}
& $fpc `
    '-B' `
    '-Mobjfpc' `
    '-Sh' `
    "-Fu$(Join-Path $projectRoot 'src\capture')" `
    "-Fu$(Join-Path $projectRoot 'src\video')" `
    "-Fu$commonUnits" `
    "-Fu$protocolUnits" `
    "-Fu$securityUnits" `
    "-Fu$sessionUnits" `
    "-FU$unitRoot" `
    "-FE$binaryRoot" `
    (Join-Path $projectRoot 'tests\VideoStaticDesktopTests.lpr')
if ($LASTEXITCODE -ne 0) {
    throw 'VideoStaticDesktopTests build failed.'
}
& $fpc `
    '-B' `
    '-Mobjfpc' `
    '-Sh' `
    "-Fu$(Join-Path $projectRoot 'src\capture')" `
    "-Fu$(Join-Path $projectRoot 'src\video')" `
    "-FU$unitRoot" `
    "-FE$binaryRoot" `
    (Join-Path $projectRoot 'tests\VideoProtocolTests.lpr')
if ($LASTEXITCODE -ne 0) {
    throw 'VideoProtocolTests build failed.'
}
& $fpc `
    '-B' `
    '-Mobjfpc' `
    '-Sh' `
    "-Fu$(Join-Path $projectRoot 'src\platform\windows')" `
    "-FU$unitRoot" `
    "-FE$binaryRoot" `
    (Join-Path $projectRoot 'tests\MediaFoundationBindingTests.lpr')
if ($LASTEXITCODE -ne 0) {
    throw 'MediaFoundationBindingTests build failed.'
}
& $fpc `
    '-B' `
    '-Mobjfpc' `
    '-Sh' `
    "-Fu$(Join-Path $projectRoot 'src\platform\windows')" `
    "-Fu$(Join-Path $projectRoot 'src\video')" `
    "-Fu$(Join-Path $projectRoot 'src\capture')" `
    "-Fu$(Join-Path $projectRoot 'src\common')" `
    "-FU$unitRoot" `
    "-FE$binaryRoot" `
    (Join-Path $projectRoot 'tests\DecoderLifetimeTests.lpr')
if ($LASTEXITCODE -ne 0) {
    throw 'DecoderLifetimeTests build failed.'
}
& $fpc `
    '-B' `
    '-Mobjfpc' `
    '-Sh' `
    "-Fu$(Join-Path $projectRoot 'src\capture')" `
    "-Fu$(Join-Path $projectRoot 'src\video')" `
    "-Fu$(Join-Path $projectRoot 'src\platform\windows')" `
    "-FU$unitRoot" `
    "-FE$binaryRoot" `
    (Join-Path $projectRoot 'tests\D3D11VideoProcessorTests.lpr')
if ($LASTEXITCODE -ne 0) {
    throw 'D3D11VideoProcessorTests build failed.'
}
& $fpc `
    '-B' `
    '-Mobjfpc' `
    '-Sh' `
    "-Fu$(Join-Path $projectRoot 'src\capture')" `
    "-Fu$(Join-Path $projectRoot 'src\video')" `
    "-Fu$(Join-Path $projectRoot 'src\platform\windows')" `
    "-Fu$commonUnits" `
    "-Fu$protocolUnits" `
    "-Fu$securityUnits" `
    "-Fu$sessionUnits" `
    "-FU$unitRoot" `
    "-FE$binaryRoot" `
    (Join-Path $projectRoot 'tests\VideoFramePreparationTests.lpr')
if ($LASTEXITCODE -ne 0) {
    throw 'VideoFramePreparationTests build failed.'
}
& $fpc `
    '-B' `
    '-Mobjfpc' `
    '-Sh' `
    "-Fu$(Join-Path $projectRoot 'src\platform\windows')" `
    "-FU$unitRoot" `
    "-FE$binaryRoot" `
    (Join-Path $projectRoot 'tests\D3D11VideoPresenterTests.lpr')
if ($LASTEXITCODE -ne 0) {
    throw 'D3D11VideoPresenterTests build failed.'
}
& $fpc `
    '-B' `
    '-Mobjfpc' `
    '-Sh' `
    "-Fu$(Join-Path $projectRoot 'src\capture')" `
    "-Fu$(Join-Path $projectRoot 'src\video')" `
    "-Fu$(Join-Path $projectRoot 'src\platform\windows')" `
    "-Fu$commonUnits" `
    "-Fu$protocolUnits" `
    "-Fu$securityUnits" `
    "-Fu$sessionUnits" `
    "-FU$unitRoot" `
    "-FE$binaryRoot" `
    (Join-Path $projectRoot 'tests\MediaFoundationH264Tests.lpr')
if ($LASTEXITCODE -ne 0) {
    throw 'MediaFoundationH264Tests build failed.'
}
& $fpc `
    '-B' `
    '-Mobjfpc' `
    '-Sh' `
    "-Fu$(Join-Path $projectRoot 'src\capture')" `
    "-Fu$(Join-Path $projectRoot 'src\video')" `
    "-Fu$commonUnits" `
    "-FU$unitRoot" `
    "-FE$binaryRoot" `
    (Join-Path $projectRoot 'tests\AsyncVideoDecoderTests.lpr')
if ($LASTEXITCODE -ne 0) {
    throw 'AsyncVideoDecoderTests build failed.'
}

& $fpc `
    '-B' `
    '-Mobjfpc' `
    '-Sh' `
    "-Fu$(Join-Path $projectRoot 'src\capture')" `
    "-Fu$(Join-Path $projectRoot 'src\video')" `
    "-Fu$(Join-Path $projectRoot 'src\platform\windows')" `
    "-Fu$commonUnits" `
    "-Fu$protocolUnits" `
    "-Fu$sessionUnits" `
    "-FU$unitRoot" `
    "-FE$binaryRoot" `
    (Join-Path $projectRoot 'tests\VideoAsyncOutputTests.lpr')
if ($LASTEXITCODE -ne 0) {
    throw 'VideoAsyncOutputTests build failed.'
}

& $fpc `
    '-B' `
    '-Mobjfpc' `
    '-Sh' `
    "-Fu$(Join-Path $projectRoot 'src\capture')" `
    "-Fu$(Join-Path $projectRoot 'src\video')" `
    "-Fu$sessionUnits" `
    "-FU$unitRoot" `
    "-FE$binaryRoot" `
    (Join-Path $projectRoot 'tests\VideoSenderPressureTests.lpr')
if ($LASTEXITCODE -ne 0) {
    throw 'VideoSenderPressureTests build failed.'
}

& $fpc `
    '-B' `
    '-Mobjfpc' `
    '-Sh' `
    "-Fu$(Join-Path $projectRoot 'src\capture')" `
    "-Fu$(Join-Path $projectRoot 'src\video')" `
    "-Fu$(Join-Path $projectRoot 'src\platform\windows')" `
    "-Fu$commonUnits" `
    "-Fu$sessionUnits" `
    "-FU$unitRoot" `
    "-FE$binaryRoot" `
    (Join-Path $projectRoot 'tests\VideoRefinementQualityTests.lpr')
if ($LASTEXITCODE -ne 0) {
    throw 'VideoRefinementQualityTests build failed.'
}

& $fpc `
    '-B' '-Mobjfpc' '-Sh' `
    "-Fu$(Join-Path $projectRoot 'src\capture')" `
    "-Fu$(Join-Path $projectRoot 'src\video')" `
    "-Fu$sessionUnits" "-FU$unitRoot" "-FE$binaryRoot" `
    (Join-Path $projectRoot 'tests\VideoTransportPressureTests.lpr')
if ($LASTEXITCODE -ne 0) {
    throw 'VideoTransportPressureTests build failed.'
}

Write-Host "Video encoding artifacts built in $binaryRoot"
