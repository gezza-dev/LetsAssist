param([switch]$ReuseValidatedCodec, [switch]$ReuseValidatedApp, [string]$ArtifactLabel='')
$ErrorActionPreference='Stop'
# The integration builder remains the shared implementation; public artifacts
# use the standard release names and refresh artifacts/bin.
& "$PSScriptRoot/package-ffmpeg-integration.ps1" -ReuseValidatedCodec:$ReuseValidatedCodec -ReuseValidatedApp:$ReuseValidatedApp -ArtifactLabel $ArtifactLabel
$releaseName='LetsAssist-0.4.10'
if($ArtifactLabel){$releaseName+='-'+$ArtifactLabel}
& "$PSScriptRoot/package-portable.ps1" -RuntimeDirectory (Join-Path $PSScriptRoot "../artifacts/$releaseName") -OutputName "$releaseName-portable"
