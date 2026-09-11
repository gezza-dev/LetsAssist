param([switch]$DirectOnly, [switch]$TimestampOnly)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$out=Join-Path $root 'artifacts/ffmpeg-integration-229'
$native=Join-Path $out 'ffmpeg'
$base=Join-Path $root 'artifacts/vendor-ffmpeg/ffmpeg-n8.1.2-51-g7ba069f4f1-win64-lgpl-shared-8.1'
$validated=Join-Path $root 'artifacts/ffmpeg-validation/v6 shipped archive'
if(-not(Test-Path "$validated/package-manifest.json")){throw 'Build and validate FFmpeg Diagnostics v6 first'}
$decoderLibraries=Join-Path $root 'artifacts/ffmpeg-decoder-libraries-229'
if(-not(Test-Path "$decoderLibraries/manifest.json")){& "$PSScriptRoot/build-ffmpeg-decoder-libraries.ps1"}
$manifest=Get-Content "$decoderLibraries/manifest.json" -Raw|ConvertFrom-Json
New-Item -ItemType Directory -Force $native,"$out/units"|Out-Null
foreach($dll in @('avcodec-62.dll','avutil-60.dll')){
 $file=$dll
 $entry=$manifest|Where-Object name -eq $file
 if((Get-FileHash "$decoderLibraries/$file").Hash -ne $entry.sha256){throw 'FFmpeg decoder library changed'}
 Copy-Item "$decoderLibraries/$file" $native
}
$vplSource=Join-Path $root 'artifacts/LetsAssist-0.3.228/ffmpeg/libvpl.dll'
if((Get-FileHash $vplSource).Hash -ne '99F3E9356D40BFBAACE4ADDA7F6A5D2B23394080C0EB1A2A79C1C4644CAE79B2'){throw 'Private VPL changed'}
Copy-Item $vplSource $native
& g++ -std=c++17 -O2 -shared -static -Wall -Wextra "-I$base/include" "$root/src/video/ffmpeg/letsassist_ffmpeg.cpp" "$root/src/video/ffmpeg/letsassist_ffmpeg_decoder.cpp" "-L$base/lib" -lavcodec -lavutil -o "$native/letsassist_ffmpeg.dll"
if($LASTEXITCODE -ne 0){throw 'FFmpeg bridge build failed'}
$fpc='C:/lazarus/fpc/3.2.2/bin/x86_64-win64/fpc.exe'
& $fpc -B -Mobjfpc -Sh "-Fu$root/src/video" "-Fu$root/src/capture" "-Fu$root/src/platform/windows" "-Fu$root/src/common" "-FU$out/units" "-FE$out" "$root/tests/FFmpegH264IntegrationTests.lpr"
if($LASTEXITCODE -ne 0){throw 'FFmpeg Pascal integration build failed'}
if($TimestampOnly){& "$out/FFmpegH264IntegrationTests.exe" --timestamp-only}elseif($DirectOnly){& "$out/FFmpegH264IntegrationTests.exe" --direct-only}else{& "$out/FFmpegH264IntegrationTests.exe"}
if($LASTEXITCODE -ne 0){throw 'FFmpeg integration tests failed'}
if(-not $DirectOnly -and -not $TimestampOnly){
 foreach($mode in @('--decode-gpu','--decode-software','--hevc-gpu','--hevc-software','--x264-gpu','--x264-software')){
  & "$out/FFmpegH264IntegrationTests.exe" $mode
  if($LASTEXITCODE -ne 0){throw "FFmpeg decoder integration failed: $mode"}
 }
}


& g++ -std=c++17 -O2 -static "$root/tests/FFmpegHardwareSelectionTests.cpp" -ld3d11 -ldxgi -o "$out/FFmpegHardwareSelectionTests.exe"
if($LASTEXITCODE -ne 0){throw 'Hardware selection test build failed'}
Push-Location $out
try{& './FFmpegHardwareSelectionTests.exe';if($LASTEXITCODE -ne 0){throw 'Hardware selection tests failed'}}finally{Pop-Location}
@('ffmpeg/letsassist_ffmpeg.dll','ffmpeg/avcodec-62.dll','ffmpeg/avutil-60.dll','ffmpeg/libvpl.dll')|ForEach-Object {[ordered]@{name=$_;sha256=(Get-FileHash (Join-Path $out $_)).Hash}}|ConvertTo-Json|Set-Content "$out/runtime-manifest.json"
