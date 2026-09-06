[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$transportPressureTestExecutable = Join-Path $projectRoot 'artifacts\bin\VideoTransportPressureTests.exe'
if (-not (Test-Path -LiteralPath $transportPressureTestExecutable -PathType Leaf)) {
    throw "Transport pressure test executable not found: $transportPressureTestExecutable"
}
& $transportPressureTestExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'Transport bitrate pressure tests failed.'
}
$asyncOutputTestExecutable = Join-Path $projectRoot 'artifacts\bin\VideoAsyncOutputTests.exe'
$senderPressureTestExecutable = Join-Path $projectRoot 'artifacts\bin\VideoSenderPressureTests.exe'
$refinementTestExecutable = Join-Path $projectRoot 'artifacts\bin\VideoRefinementQualityTests.exe'
$testExecutable = Join-Path $projectRoot 'artifacts\bin\VideoEncodingTests.exe'
$cAbiExecutable = Join-Path $projectRoot 'artifacts\bin\LetsAssistMediaFoundationCAbi.exe'
$bindingTestExecutable = Join-Path $projectRoot 'artifacts\bin\MediaFoundationBindingTests.exe'
$lifetimeTestExecutable = Join-Path $projectRoot 'artifacts\bin\DecoderLifetimeTests.exe'
$d3d11VideoTestExecutable = Join-Path $projectRoot 'artifacts\bin\D3D11VideoProcessorTests.exe'
$d3d11PresenterTestExecutable = Join-Path $projectRoot 'artifacts\bin\D3D11VideoPresenterTests.exe'
$h264TestExecutable = Join-Path $projectRoot 'artifacts\bin\MediaFoundationH264Tests.exe'
$protocolTestExecutable = Join-Path $projectRoot 'artifacts\bin\VideoProtocolTests.exe'
$latestFrameTestExecutable = Join-Path $projectRoot 'artifacts\bin\LatestVideoFrameTests.exe'
$asyncDecoderTestExecutable = Join-Path $projectRoot 'artifacts\bin\AsyncVideoDecoderTests.exe'
$staticDesktopTestExecutable = Join-Path $projectRoot 'artifacts\bin\VideoStaticDesktopTests.exe'
$preparationTestExecutable = Join-Path $projectRoot 'artifacts\bin\VideoFramePreparationTests.exe'

foreach ($requiredFile in @($testExecutable, $protocolTestExecutable, $latestFrameTestExecutable, $asyncDecoderTestExecutable, $staticDesktopTestExecutable, $preparationTestExecutable, $cAbiExecutable, $bindingTestExecutable, $d3d11VideoTestExecutable, $d3d11PresenterTestExecutable, $h264TestExecutable)) {
    if (-not (Test-Path -LiteralPath $requiredFile -PathType Leaf)) {
        throw "Video encoding test executable not found: $requiredFile"
    }
}

if (-not (Test-Path -LiteralPath $asyncOutputTestExecutable -PathType Leaf)) {
    throw "Async output test executable not found: $asyncOutputTestExecutable"
}
& $asyncOutputTestExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'Asynchronous encoder output tests failed.'
}

if (-not (Test-Path -LiteralPath $senderPressureTestExecutable -PathType Leaf)) {
    throw "Sender pressure test executable not found: $senderPressureTestExecutable"
}
& $senderPressureTestExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'Sender bitrate pressure tests failed.'
}

& $latestFrameTestExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'Latest decoded video frame test failed.'
}

& $staticDesktopTestExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'Static desktop delivery, watchdog and refinement tests failed.'
}

if (-not (Test-Path -LiteralPath $refinementTestExecutable -PathType Leaf)) {
    throw "Quality refinement test executable not found: $refinementTestExecutable"
}
& $refinementTestExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'Real codec quality refinement tests failed.'
}

& $preparationTestExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'GPU frame preparation and visible-size decoding tests failed.'
}

& $asyncDecoderTestExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'Asynchronous video decoder test failed.'
}

& $cAbiExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'Media Foundation C ABI/runtime test failed.'
}

& $lifetimeTestExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'LetsAssist decoder lifetime tests failed.'
}

& $bindingTestExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'Media Foundation Pascal binding test failed.'
}

& $d3d11VideoTestExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'D3D11 BGRA-to-NV12 DXGI surface test failed.'
}

& $d3d11PresenterTestExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'D3D11 swap-chain video presenter test failed.'
}

& $h264TestExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'Media Foundation H.264 encoding test failed.'
}

& $protocolTestExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'Video wire protocol test failed.'
}

& $testExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'Video encoder boundary test failed.'
}
