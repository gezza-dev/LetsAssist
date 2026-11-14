param([switch]$ReuseValidatedCodec, [switch]$ReuseValidatedApp, [string]$ArtifactLabel='', [string]$DependencyRoot='')
$ErrorActionPreference='Stop'
# The integration builder remains the shared implementation; public artifacts
# use the standard release names and refresh artifacts/bin.
& "$PSScriptRoot/package-ffmpeg-integration.ps1" -ReuseValidatedCodec:$ReuseValidatedCodec -ReuseValidatedApp:$ReuseValidatedApp -ArtifactLabel $ArtifactLabel -DependencyRoot $DependencyRoot
$root=Split-Path -Parent $PSScriptRoot
$version=[regex]::Match([IO.File]::ReadAllText("$root/src/common/LetsAssistVersion.pas"),"LETSASSIST_VERSION\s*=\s*'([^']+)'").Groups[1].Value
if(-not $version){throw 'Application version not found'}
$releaseName="LetsAssist-$version"
if($ArtifactLabel){$releaseName+='-'+$ArtifactLabel}
& "$PSScriptRoot/package-portable.ps1" -RuntimeDirectory (Join-Path $PSScriptRoot "../artifacts/$releaseName") -OutputName "$releaseName-windows-x64"
