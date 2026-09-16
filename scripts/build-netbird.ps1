[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$bridgeRoot = Join-Path $projectRoot 'native\netbird'
$binaryRoot = Join-Path $projectRoot 'artifacts\bin'
$unitRoot = Join-Path $projectRoot 'artifacts\units'
$fpc = 'C:\lazarus\fpc\3.2.2\bin\x86_64-win64\fpc.exe'

# Deliberately not part of scripts\build.ps1. The Go toolchain and a MinGW C
# compiler are needed only for the NetBird bridge, and an application built
# without them is a LetsAssist that cannot reach an overlay network - which is
# a reduced LetsAssist, not a broken one. Requiring Go to build the video
# encoder would be the wrong trade.
if (-not (Get-Command go -ErrorAction SilentlyContinue)) {
    throw 'The Go toolchain was not found in PATH. Install Go to build the NetBird bridge.'
}
if (-not (Get-Command gcc -ErrorAction SilentlyContinue)) {
    throw 'A gcc-compatible C compiler was not found in PATH. cgo needs one, and c-shared on Windows needs cgo.'
}

New-Item -ItemType Directory -Force -Path $binaryRoot, $unitRoot | Out-Null

& "$PSScriptRoot/prepare-netbird-proxy.ps1"

$library = Join-Path $binaryRoot 'LetsAssistNetBird.dll'
Push-Location $bridgeRoot
try {
    $env:CGO_ENABLED = '1'
    # -s -w drops the symbol table and DWARF: the library carries most of
    # NetBird and halves, from 62 MB to about 32 MB, for debugging information
    # that is of no use in a shipped build.
    & go build -buildmode=c-shared -trimpath -ldflags '-s -w' -o $library .
    if ($LASTEXITCODE -ne 0) {
        throw 'LetsAssist NetBird bridge build failed.'
    }
}
finally {
    Pop-Location
}

$sizeMb = [Math]::Round((Get-Item $library).Length / 1MB, 1)
Write-Host "LetsAssist NetBird bridge: $sizeMb MB"

& $fpc `
    '-B' `
    '-Mobjfpc' `
    '-Sh' `
    "-Fu$(Join-Path $projectRoot 'src\platform\netbird')" `
    "-Fu$(Join-Path $projectRoot 'src\common')" `
    "-FU$unitRoot" `
    "-o$(Join-Path $binaryRoot 'NetBirdBridgeTests.exe')" `
    (Join-Path $projectRoot 'tests\NetBirdBridgeTests.lpr')
if ($LASTEXITCODE -ne 0) {
    throw 'LetsAssist NetBird bridge test build failed.'
}

Write-Host 'LetsAssist NetBird bridge build: OK'
