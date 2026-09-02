[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

& "$PSScriptRoot\test-core.ps1"
& "$PSScriptRoot\test-app.ps1"
& "$PSScriptRoot\test-network.ps1"
& "$PSScriptRoot\test-capture.ps1"
& "$PSScriptRoot\test-video.ps1"
& "$PSScriptRoot\test-input.ps1"
& "$PSScriptRoot\test-crypto.ps1"

Write-Host 'LetsAssist 0.3.154 tests: OK'
