param([switch]$DirectOnly, [switch]$TimestampOnly)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$out=Join-Path $root 'artifacts/ffmpeg-integration-221'
$native=Join-Path $out 'ffmpeg'
$base=Join-Path $root 'artifacts/vendor-ffmpeg/ffmpeg-n8.1.2-51-g7ba069f4f1-win64-lgpl-shared-8.1'
$validated=Join-Path $root 'artifacts/ffmpeg-validation/v6 shipped archive'
if(-not(Test-Path "$validated/package-manifest.json")){throw 'Build and validate FFmpeg Diagnostics v6 first'}
$manifest=Get-Content "$validated/package-manifest.json" -Raw|ConvertFrom-Json
New-Item -ItemType Directory -Force $native,"$out/units"|Out-Null
foreach($dll in @('avcodec-62.dll','avutil-60.dll')){
 $file="experiment/$dll"
 $entry=$manifest|Where-Object name -eq $file
 if((Get-FileHash "$validated/$file").Hash -ne $entry.sha256){throw 'Validated FFmpeg library changed'}
 Copy-Item "$validated/$file" $native
}
& g++ -std=c++17 -O2 -shared -static -Wall -Wextra "-I$base/include" "$root/src/video/ffmpeg/letsassist_ffmpeg.cpp" "-L$base/lib" -lavcodec -lavutil -o "$native/letsassist_ffmpeg.dll"
if($LASTEXITCODE -ne 0){throw 'FFmpeg bridge build failed'}
$fpc='C:/lazarus/fpc/3.2.2/bin/x86_64-win64/fpc.exe'
& $fpc -B -Mobjfpc -Sh "-Fu$root/src/video" "-Fu$root/src/capture" "-Fu$root/src/platform/windows" "-Fu$root/src/common" "-FU$out/units" "-FE$out" "$root/tests/FFmpegH264IntegrationTests.lpr"
if($LASTEXITCODE -ne 0){throw 'FFmpeg Pascal integration build failed'}
if($TimestampOnly){& "$out/FFmpegH264IntegrationTests.exe" --timestamp-only}elseif($DirectOnly){& "$out/FFmpegH264IntegrationTests.exe" --direct-only}else{& "$out/FFmpegH264IntegrationTests.exe"}
if($LASTEXITCODE -ne 0){throw 'FFmpeg integration tests failed'}
