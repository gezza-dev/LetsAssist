[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$testExecutable = Join-Path $projectRoot 'artifacts\bin\VideoEncodingTests.exe'

if (-not (Test-Path -LiteralPath $testExecutable -PathType Leaf)) {
    throw "Video encoding test executable not found: $testExecutable"
}

& $testExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'Video encoder boundary test failed.'
}
