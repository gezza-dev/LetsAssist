param([switch]$ReuseValidatedCodec, [switch]$ReuseValidatedApp)
$ErrorActionPreference='Stop'
# The integration builder remains the shared implementation; public artifacts
# use the standard release names and refresh artifacts/bin.
& "$PSScriptRoot/package-ffmpeg-integration.ps1" -ReuseValidatedCodec:$ReuseValidatedCodec -ReuseValidatedApp:$ReuseValidatedApp
& "$PSScriptRoot/package-portable.ps1"
