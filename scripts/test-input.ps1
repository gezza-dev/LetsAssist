[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$windowsOverlayTestExecutable = Join-Path $projectRoot 'artifacts\bin\WindowsOverlayTests.exe'
$testExecutable = Join-Path $projectRoot 'artifacts\bin\InputProtocolTests.exe'
$windowsTestExecutable = Join-Path $projectRoot 'artifacts\bin\WindowsRemoteInputTests.exe'
$coordinateTestExecutable = Join-Path $projectRoot 'artifacts\bin\RemoteInputCoordinatesTests.exe'
$cursorTestExecutable = Join-Path $projectRoot 'artifacts\bin\CursorProtocolTests.exe'
$windowsCursorTestExecutable = Join-Path $projectRoot 'artifacts\bin\WindowsCursorStateTests.exe'
$windowsCursorRenderingTestExecutable = Join-Path $projectRoot 'artifacts\bin\WindowsCursorRenderingTests.exe'
$windowsProcessMetricsTestExecutable = Join-Path $projectRoot 'artifacts\bin\WindowsProcessMetricsTests.exe'

if (-not (Test-Path -LiteralPath $testExecutable -PathType Leaf)) {
    throw "Remote input protocol test executable not found: $testExecutable"
}
if (-not (Test-Path -LiteralPath $windowsTestExecutable -PathType Leaf)) {
    throw "Windows remote input test executable not found: $windowsTestExecutable"
}
if (-not (Test-Path -LiteralPath $coordinateTestExecutable -PathType Leaf)) {
    throw "Remote input coordinate test executable not found: $coordinateTestExecutable"
}
if (-not (Test-Path -LiteralPath $cursorTestExecutable -PathType Leaf)) {
    throw "Remote cursor protocol test executable not found: $cursorTestExecutable"
}
if (-not (Test-Path -LiteralPath $windowsCursorTestExecutable -PathType Leaf)) {
    throw "Windows remote cursor test executable not found: $windowsCursorTestExecutable"
}
if (-not (Test-Path -LiteralPath $windowsCursorRenderingTestExecutable -PathType Leaf)) {
    throw "Windows cursor rendering test executable not found: $windowsCursorRenderingTestExecutable"
}
if (-not (Test-Path -LiteralPath $windowsProcessMetricsTestExecutable -PathType Leaf)) {
    throw "Windows process metric test executable not found: $windowsProcessMetricsTestExecutable"
}

if (-not (Test-Path -LiteralPath $windowsOverlayTestExecutable -PathType Leaf)) {
    throw "Native overlay test executable not found: $windowsOverlayTestExecutable"
}
& $windowsOverlayTestExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'Native overlay tests failed.'
}

& (Join-Path $projectRoot 'artifacts\bin\BannerClickThroughTests.exe')
if ($LASTEXITCODE -ne 0) { throw 'Banner click-through tests failed.' }

& $cursorTestExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'Remote cursor protocol tests failed.'
}

& $testExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'Remote input protocol tests failed.'
}

& $windowsTestExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'Windows remote input mapping tests failed.'
}

& $windowsCursorTestExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'Windows remote cursor mapping tests failed.'
}

& $windowsCursorRenderingTestExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'Windows cursor rendering tests failed.'
}

& $coordinateTestExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'Remote input coordinate tests failed.'
}

& $windowsProcessMetricsTestExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'Windows process resource metric tests failed.'
}

$passwordEntryTestExecutable = Join-Path $projectRoot 'artifacts\bin\PasswordEntryTests.exe'
if (-not (Test-Path -LiteralPath $passwordEntryTestExecutable -PathType Leaf)) {
    throw 'PasswordEntryTests executable missing; run build-input.ps1 first.'
}
& $passwordEntryTestExecutable
if ($LASTEXITCODE -ne 0) { throw 'Shared password entry tests failed.' }
