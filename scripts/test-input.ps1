[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$testExecutable = Join-Path $projectRoot 'artifacts\bin\InputProtocolTests.exe'

if (-not (Test-Path -LiteralPath $testExecutable -PathType Leaf)) {
    throw "Remote input protocol test executable not found: $testExecutable"
}

& $testExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'Remote input protocol tests failed.'
}
