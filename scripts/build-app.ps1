[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$lazbuild = 'C:\lazarus\lazbuild.exe'
$projectFile = Join-Path $projectRoot 'src\gui\LetsAssist.lpi'
$binaryRoot = Join-Path $projectRoot 'artifacts\bin'

if (-not (Test-Path -LiteralPath $lazbuild -PathType Leaf)) {
    throw "Lazarus build tool not found: $lazbuild"
}

New-Item -ItemType Directory -Force -Path $binaryRoot | Out-Null
& $lazbuild '--build-mode=Release' $projectFile
if ($LASTEXITCODE -ne 0) {
    throw 'LetsAssist application build failed.'
}

if (-not (Test-Path -LiteralPath (Join-Path $binaryRoot 'LetsAssist.exe'))) {
    throw 'LetsAssist.exe was not produced.'
}
if (-not (Test-Path -LiteralPath (Join-Path $binaryRoot 'msquic.dll'))) {
    throw 'msquic.dll is missing; run scripts\fetch-msquic.ps1 first.'
}
if (-not (Test-Path -LiteralPath (Join-Path $binaryRoot 'msquic-openssl.dll'))) {
    throw 'msquic-openssl.dll is missing; run scripts\fetch-msquic.ps1 first.'
}
if (-not (Test-Path -LiteralPath (Join-Path $binaryRoot 'letsassist_crypto.dll'))) {
    throw 'letsassist_crypto.dll is missing; run scripts\build-crypto.ps1 first.'
}
Write-Host "LetsAssist application built in $binaryRoot"
