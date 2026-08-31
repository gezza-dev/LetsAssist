[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$binaryRoot = Join-Path $projectRoot 'artifacts\bin'
$unitRoot = Join-Path $projectRoot 'artifacts\units'
$fpc = 'C:\lazarus\fpc\3.2.2\bin\x86_64-win64\fpc.exe'

New-Item -ItemType Directory -Force -Path $binaryRoot, $unitRoot | Out-Null

& $fpc `
    '-B' `
    '-Mobjfpc' `
    '-Sh' `
    "-Fu$(Join-Path $projectRoot 'src\session')" `
    "-Fu$(Join-Path $projectRoot 'src\platform\windows')" `
    "-Fu$(Join-Path $projectRoot 'src\common')" `
    "-Fu$(Join-Path $projectRoot 'src\security')" `
    "-FU$unitRoot" `
    "-o$(Join-Path $binaryRoot 'RendezvousTransportTests.exe')" `
    (Join-Path $projectRoot 'tests\RendezvousTransportTests.lpr')
if ($LASTEXITCODE -ne 0) {
    throw 'LetsAssist rendezvous transport build failed.'
}

& $fpc `
    '-B' `
    '-Mobjfpc' `
    '-Sh' `
    "-Fu$(Join-Path $projectRoot 'src\session')" `
    "-Fu$(Join-Path $projectRoot 'src\platform\windows')" `
    "-Fu$(Join-Path $projectRoot 'src\common')" `
    "-Fu$(Join-Path $projectRoot 'src\security')" `
    "-FU$unitRoot" `
    "-o$(Join-Path $binaryRoot 'RendezvousClientTests.exe')" `
    (Join-Path $projectRoot 'tests\RendezvousClientTests.lpr')
if ($LASTEXITCODE -ne 0) {
    throw 'LetsAssist rendezvous client build failed.'
}

Write-Host 'LetsAssist rendezvous transport build: OK'
