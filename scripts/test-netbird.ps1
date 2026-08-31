[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$binaryRoot = Join-Path $projectRoot 'artifacts\bin'

$test = Join-Path $binaryRoot 'NetBirdBridgeTests.exe'
if (-not (Test-Path -LiteralPath $test -PathType Leaf)) {
    throw "NetBird bridge test not found: $test. Run scripts\build-netbird.ps1 first."
}

& $test
if ($LASTEXITCODE -ne 0) {
    throw 'LetsAssist NetBird bridge tests failed.'
}
