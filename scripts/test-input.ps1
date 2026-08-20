[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$testExecutable = Join-Path $projectRoot 'artifacts\bin\InputProtocolTests.exe'
$windowsTestExecutable = Join-Path $projectRoot 'artifacts\bin\WindowsRemoteInputTests.exe'
$coordinateTestExecutable = Join-Path $projectRoot 'artifacts\bin\RemoteInputCoordinatesTests.exe'

if (-not (Test-Path -LiteralPath $testExecutable -PathType Leaf)) {
    throw "Remote input protocol test executable not found: $testExecutable"
}
if (-not (Test-Path -LiteralPath $windowsTestExecutable -PathType Leaf)) {
    throw "Windows remote input test executable not found: $windowsTestExecutable"
}
if (-not (Test-Path -LiteralPath $coordinateTestExecutable -PathType Leaf)) {
    throw "Remote input coordinate test executable not found: $coordinateTestExecutable"
}

& $testExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'Remote input protocol tests failed.'
}

& $windowsTestExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'Windows remote input mapping tests failed.'
}

& $coordinateTestExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'Remote input coordinate tests failed.'
}
