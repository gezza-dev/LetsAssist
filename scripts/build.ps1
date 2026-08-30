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

Write-Host 'LetsAssist 0.3.108 build: OK'
