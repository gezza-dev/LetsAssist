[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$testExecutable = Join-Path $projectRoot 'artifacts\bin\ScreenCaptureTests.exe'

if (-not (Test-Path -LiteralPath $testExecutable -PathType Leaf)) {
    throw "Screen capture test executable not found: $testExecutable"
}

& $testExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'Windows screen capture test failed.'
}
