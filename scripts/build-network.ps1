[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$fpc = 'C:\lazarus\fpc\3.2.2\bin\x86_64-win64\fpc.exe'
$binaryRoot = Join-Path $projectRoot 'artifacts\bin'
$unitRoot = Join-Path $projectRoot 'artifacts\units'
$msQuicUnits = Join-Path $projectRoot 'src\transport\msquic'
$windowsUnits = Join-Path $projectRoot 'src\platform\windows'
$commonUnits = Join-Path $projectRoot 'src\common'
$inputUnits = Join-Path $projectRoot 'src\input'
$protocolUnits = Join-Path $projectRoot 'src\protocol'
$sessionUnits = Join-Path $projectRoot 'src\session'
$securityUnits = Join-Path $projectRoot 'src\security'
$captureUnits = Join-Path $projectRoot 'src\capture'
$videoUnits = Join-Path $projectRoot 'src\video'

if (-not (Test-Path -LiteralPath $fpc -PathType Leaf)) {
    throw "Free Pascal compiler not found: $fpc"
}

New-Item -ItemType Directory -Force -Path $binaryRoot, $unitRoot | Out-Null

foreach ($testName in @(
    'MsQuicAbiTests',
    'WindowsPlatformCompatibilityTests',
    'VideoSessionPipelineTests',
    'MsQuicSessionIntegrationTests'
)) {
    & $fpc `
        '-B' `
        '-Mobjfpc' `
        '-Sh' `
        "-Fu$commonUnits" `
        "-Fu$inputUnits" `
        "-Fu$protocolUnits" `
        "-Fu$sessionUnits" `
        "-Fu$securityUnits" `
        "-Fu$captureUnits" `
        "-Fu$videoUnits" `
        "-Fu$msQuicUnits" `
        "-Fu$windowsUnits" `
        "-FU$unitRoot" `
        "-FE$binaryRoot" `
        (Join-Path $projectRoot "tests\$testName.lpr")
    if ($LASTEXITCODE -ne 0) {
        throw "$testName build failed."
    }
}

Write-Host "Network artifacts built in $binaryRoot"
