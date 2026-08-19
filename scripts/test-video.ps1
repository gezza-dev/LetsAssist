[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$testExecutable = Join-Path $projectRoot 'artifacts\bin\VideoEncodingTests.exe'
$cAbiExecutable = Join-Path $projectRoot 'artifacts\bin\LetsAssistMediaFoundationCAbi.exe'
$bindingTestExecutable = Join-Path $projectRoot 'artifacts\bin\MediaFoundationBindingTests.exe'
$h264TestExecutable = Join-Path $projectRoot 'artifacts\bin\MediaFoundationH264Tests.exe'
$protocolTestExecutable = Join-Path $projectRoot 'artifacts\bin\VideoProtocolTests.exe'
$latestFrameTestExecutable = Join-Path $projectRoot 'artifacts\bin\LatestVideoFrameTests.exe'

foreach ($requiredFile in @($testExecutable, $protocolTestExecutable, $latestFrameTestExecutable, $cAbiExecutable, $bindingTestExecutable, $h264TestExecutable)) {
    if (-not (Test-Path -LiteralPath $requiredFile -PathType Leaf)) {
        throw "Video encoding test executable not found: $requiredFile"
    }
}

& $latestFrameTestExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'Latest decoded video frame test failed.'
}

& $cAbiExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'Media Foundation C ABI/runtime test failed.'
}

& $bindingTestExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'Media Foundation Pascal binding test failed.'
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
