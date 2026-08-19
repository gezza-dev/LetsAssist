[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$testExecutable = Join-Path $projectRoot 'artifacts\bin\ScreenCaptureTests.exe'
$cAbiExecutable = Join-Path $projectRoot 'artifacts\bin\LetsAssistCaptureCAbi.exe'

foreach ($requiredFile in @($testExecutable, $cAbiExecutable)) {
    if (-not (Test-Path -LiteralPath $requiredFile -PathType Leaf)) {
        throw "Screen capture test executable not found: $requiredFile"
    }
}

& $cAbiExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'D3D11/DXGI C ABI test failed.'
}
& $testExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'Windows screen capture test failed.'
}
