param([switch]$ReuseValidatedCodec, [switch]$ReuseValidatedApp, [string]$ArtifactLabel='', [switch]$IncludeQuickTunnel=$true)
$ErrorActionPreference='Stop'
# The integration builder remains the shared implementation; public artifacts
# use the standard release names and refresh artifacts/bin.
& "$PSScriptRoot/package-ffmpeg-integration.ps1" -ReuseValidatedCodec:$ReuseValidatedCodec -ReuseValidatedApp:$ReuseValidatedApp -ArtifactLabel $ArtifactLabel -IncludeQuickTunnel:$IncludeQuickTunnel
$releaseName='LetsAssist-0.5.1'
if($ArtifactLabel){$releaseName+='-'+$ArtifactLabel}
& "$PSScriptRoot/package-portable.ps1" -RuntimeDirectory (Join-Path $PSScriptRoot "../artifacts/$releaseName") -OutputName "$releaseName-portable"
