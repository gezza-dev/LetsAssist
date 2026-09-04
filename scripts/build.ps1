[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

& "$PSScriptRoot\fetch-msquic.ps1"
& "$PSScriptRoot\build-crypto.ps1"
& "$PSScriptRoot\build-core.ps1"
& "$PSScriptRoot\build-network.ps1"
& "$PSScriptRoot\build-capture.ps1"
& "$PSScriptRoot\build-video.ps1"
& "$PSScriptRoot\build-input.ps1"
& "$PSScriptRoot\build-c-abi.cmd"
if ($LASTEXITCODE -ne 0) {
    throw 'C ABI build failed.'
}
& "$PSScriptRoot\build-app.ps1"

# Read from the source rather than repeated here, for the reason in test.ps1:
# this line and that one had both said 0.3.162 for fourteen versions.
$versionSource = Join-Path $PSScriptRoot '..\src\common\LetsAssistVersion.pas'
$versionMatch = Select-String -Path $versionSource `
    -Pattern "LETSASSIST_VERSION\s*=\s*'([^']+)'" | Select-Object -First 1
if (-not $versionMatch) {
    throw "Cannot read LETSASSIST_VERSION from $versionSource"
}
$version = $versionMatch.Matches[0].Groups[1].Value

Write-Host "LetsAssist $version build: OK"
