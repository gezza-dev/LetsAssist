param()
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$vendor=Join-Path $root 'artifacts/vendor-ffmpeg'
$name='ffmpeg-n8.1.2-51-g7ba069f4f1-win64-lgpl-shared-8.1'
$url="https://github.com/BtbN/FFmpeg-Builds/releases/download/autobuild-2026-09-08-23-15/$name.zip"
$sha='6b04a3cc5def603c116af9d84a193537537d3f3ec5fa7bb54150e556601749bf'
New-Item -ItemType Directory -Force $vendor | Out-Null
$archive=Join-Path $vendor 'ffmpeg.zip'
if(-not(Test-Path -LiteralPath $archive)){Invoke-WebRequest $url -OutFile $archive}
if((Get-FileHash -LiteralPath $archive).Hash -ne $sha){throw 'FFmpeg archive checksum mismatch'}
$base=Join-Path $vendor $name
if(-not(Test-Path -LiteralPath "$base/include/libavcodec/avcodec.h")){Expand-Archive -LiteralPath $archive -DestinationPath $vendor}
$vpl=Join-Path $root 'artifacts/vendor-libvpl'
$vplRevision='674d015bcb294bc39fa276e99a652ea045423e82'
if(-not(Test-Path "$vpl/.git")){
    git clone --no-checkout https://github.com/intel/libvpl.git $vpl
    if($LASTEXITCODE -ne 0){throw 'VPL headers download failed'}
    git -C $vpl checkout --detach $vplRevision
    if($LASTEXITCODE -ne 0){throw 'VPL header checkout failed'}
}
if((git -C $vpl rev-parse HEAD) -ne $vplRevision){throw 'Unexpected VPL header revision'}
& "$PSScriptRoot/build-ffmpeg-bitrate-limit.ps1"
$output=Join-Path $root 'artifacts/ffmpeg-diagnostics-v6'
New-Item -ItemType Directory -Force $output | Out-Null
& g++ -std=c++17 -O2 -static "-I$base/include" "-I$vpl/api/vpl" "$root/tools/hevc/FFmpegProbe.cpp" "-L$base/lib" -lavcodec -lavutil -lpsapi -o "$output/FFmpegProbe.exe"
if($LASTEXITCODE -ne 0){throw 'FFmpeg diagnostic compilation failed'}
Copy-Item "$output/FFmpegProbe.exe" "$output/experiment/FFmpegProbe.exe"
Copy-Item "$base/bin/avcodec-62.dll","$base/bin/avutil-60.dll","$base/bin/swresample-6.dll" $output
Copy-Item "$base/LICENSE.txt" "$output/FFmpeg-LICENSE.txt"
if(-not(Test-Path "$vendor/COPYING.GPLv3")){Invoke-WebRequest 'https://raw.githubusercontent.com/FFmpeg/FFmpeg/7ba069f4f1/COPYING.GPLv3' -OutFile "$vendor/COPYING.GPLv3"}
if((Get-FileHash "$vendor/COPYING.GPLv3").Hash -ne '8ceb4b9ee5adedde47b31e975c1d90c73ad27b6b165a1dcd80c7c545eb65b903'){throw 'GPL text hash mismatch'}
Copy-Item "$vendor/COPYING.GPLv3" "$output/GPLv3.txt"
Copy-Item "$root/LICENSE" "$output/LetsAssist-LICENSE.txt"
Copy-Item "$vpl/LICENSE" "$output/Intel-VPL-LICENSE.txt"
Copy-Item "$root/tools/hevc/Run-FFmpeg-Diagnostics-v6.ps1","$root/tools/hevc/Run-FFmpeg-Diagnostics-v6.cmd","$root/tools/hevc/FFmpegProbe.cpp" $output
Copy-Item "$root/tools/hevc/FFMPEG-V6-README.txt" "$output/README.txt"
@"
Unmodified FFmpeg LGPL shared binaries from BtbN FFmpeg-Builds.
Build: $name
Archive: $url
Archive SHA256: $sha
FFmpeg source: https://github.com/FFmpeg/FFmpeg/tree/7ba069f4f1
Build recipes and dependency sources: https://github.com/BtbN/FFmpeg-Builds
Pinned build release: https://github.com/BtbN/FFmpeg-Builds/releases/tag/autobuild-2026-09-08-23-15
FFmpeg license/configuration are also emitted by FFmpegProbe inventory.
This package uses dynamic linking; replacement libraries must preserve the ABI.
The separate diagnostic source FFmpegProbe.cpp is included.
Build command: g++ -std=c++17 -O2 -static -I<ffmpeg>/include -I<libvpl>/api/vpl FFmpegProbe.cpp -L<ffmpeg>/lib -lavcodec -lavutil -lpsapi -o FFmpegProbe.exe
Intel headers (QSV public frame-pool structure only): https://github.com/intel/libvpl/tree/$vplRevision
No Intel SDK DLL or RustDesk source is bundled.
The experiment subfolder is a separate minimal patched FFmpeg build. See its
BUILD-NOTES.txt, source patch, build recipes and GPL license. It depends on
the system Intel VPL dispatcher and is not substituted for the BtbN libraries.
"@ | Set-Content "$output/THIRD-PARTY.txt" -Encoding UTF8
Copy-Item "$root/artifacts/vendor-x264-v6/COPYING" "$output/experiment/x264-LICENSE.txt"
git -C "$root/artifacts/vendor-x264-v6" archive --format=tar.gz --output="$output/experiment/x264-source.tar.gz" 0480cb05fa188d37ae87e8f4fd8f1aea3711f7ee
if($LASTEXITCODE -ne 0){throw 'x264 source archive failed'}
git -C "$root/artifacts/ffmpeg-source-v6" archive --format=tar.gz --output="$output/experiment/ffmpeg-source.tar.gz" 7ba069f4f11d126f52a740156dbab6476a8a865a
if($LASTEXITCODE -ne 0){throw 'FFmpeg source archive failed'}
$files=@('FFmpegProbe.exe','avcodec-62.dll','avutil-60.dll','swresample-6.dll','Run-FFmpeg-Diagnostics-v6.ps1','Run-FFmpeg-Diagnostics-v6.cmd','README.txt','THIRD-PARTY.txt','FFmpeg-LICENSE.txt','GPLv3.txt','LetsAssist-LICENSE.txt','Intel-VPL-LICENSE.txt','FFmpegProbe.cpp')
$files+=@('experiment/FFmpegProbe.exe','experiment/avcodec-62.dll','experiment/avutil-60.dll','experiment/FFmpeg-LICENSE.txt','experiment/BUILD-NOTES.txt','experiment/bitrate-limit-v6.patch','experiment/build-ffmpeg-bitrate-limit.ps1','experiment/configure-ffmpeg-comparison.sh','experiment/build-x264-diagnostic-v6.sh','experiment/x264-LICENSE.txt','experiment/x264-source.tar.gz','experiment/ffmpeg-source.tar.gz')
$files|ForEach-Object {[ordered]@{name=$_;sha256=(Get-FileHash -LiteralPath (Join-Path $output $_)).Hash}}|ConvertTo-Json|Set-Content "$output/package-manifest.json" -Encoding UTF8
$files+='package-manifest.json'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zipPath=Join-Path $root 'artifacts/LetsAssist-FFmpeg-Diagnostics-v6.zip'
$zipStream=[IO.File]::Open($zipPath,[IO.FileMode]::Create)
$zip=[IO.Compression.ZipArchive]::new($zipStream,[IO.Compression.ZipArchiveMode]::Create)
try{foreach($file in $files){$null=[IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip,(Join-Path $output $file),$file)}}finally{$zip.Dispose();$zipStream.Dispose()}
Write-Host "Package: $root/artifacts/LetsAssist-FFmpeg-Diagnostics-v6.zip"
