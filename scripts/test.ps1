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

# Read from the source rather than repeated here. This line said 0.3.162 for
# fourteen versions, which is the same drift the version unit exists to
# prevent: a number written down in a second place stops being true the first
# time somebody changes the first place.
$versionSource = Join-Path $PSScriptRoot '..\src\common\LetsAssistVersion.pas'
$versionMatch = Select-String -Path $versionSource `
    -Pattern "LETSASSIST_VERSION\s*=\s*'([^']+)'" | Select-Object -First 1
if (-not $versionMatch) {
    throw "Cannot read LETSASSIST_VERSION from $versionSource"
}
$version = $versionMatch.Matches[0].Groups[1].Value

Write-Host "LetsAssist $version tests: OK"
