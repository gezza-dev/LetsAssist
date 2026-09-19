[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

# Build first, always.
#
# Every test-*.ps1 below runs whatever executables happen to be sitting in
# artifacts\bin; none of them compiles. So this script used to answer a
# question nobody was asking - "did the last build pass its tests" - while
# reading as though it answered "does the working copy pass its tests".
#
# That is not theoretical. A version bump once changed LETSASSIST_VERSION and
# not LETSASSIST_VERSION_PATCH. ProtocolTests exists to catch precisely that
# mismatch, and would have, but ProtocolTests.exe predated the change: two
# green suites in a row, and the build went into a two-machine physical test
# announcing 0.3.175 while calling itself 0.3.176. One rebuild found it in
# seconds.
#
# Running the tests without building is still possible and still sometimes
# right - call the individual test-*.ps1 scripts, which are unchanged. The
# difference is that it now has to be asked for.
& "$PSScriptRoot\build.ps1"

& "$PSScriptRoot\test-core.ps1"
& "$PSScriptRoot\test-app.ps1"
& "$PSScriptRoot\test-shutdown.ps1"
& "$PSScriptRoot\test-network.ps1"
& "$PSScriptRoot\test-capture.ps1"
& "$PSScriptRoot\test-video.ps1"
& "$PSScriptRoot\test-input.ps1"
& "$PSScriptRoot\test-crypto.ps1"
& "$PSScriptRoot\test-public-rendezvous.ps1"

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
