[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$fpc = 'C:\lazarus\fpc\3.2.2\bin\x86_64-win64\fpc.exe'
$binaryRoot = Join-Path $projectRoot 'artifacts\bin'
$unitRoot = Join-Path $projectRoot 'artifacts\units'

if (-not (Test-Path -LiteralPath $fpc -PathType Leaf)) {
    throw "Free Pascal compiler not found: $fpc"
}

New-Item -ItemType Directory -Force -Path $binaryRoot, $unitRoot | Out-Null
& $fpc `
    '-B' `
    '-Mobjfpc' `
    '-Sh' `
    "-Fu$(Join-Path $projectRoot 'src\capture')" `
    "-Fu$(Join-Path $projectRoot 'src\video')" `
    "-FU$unitRoot" `
    "-FE$binaryRoot" `
    (Join-Path $projectRoot 'tests\VideoEncodingTests.lpr')
if ($LASTEXITCODE -ne 0) {
    throw 'VideoEncodingTests build failed.'
}

Write-Host "Video encoding artifacts built in $binaryRoot"
