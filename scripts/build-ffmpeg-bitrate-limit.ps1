param()
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$source=Join-Path $root 'artifacts/ffmpeg-source-v6'
$revision='7ba069f4f11d126f52a740156dbab6476a8a865a'
$bash=Join-Path ${env:ProgramFiles} 'Git/bin/bash.exe'
if(-not(Test-Path -LiteralPath $bash)){throw 'Git Bash is required for the FFmpeg experiment build'}
if(-not(Test-Path "$source/.git")){
    git -c core.autocrlf=false clone --no-checkout https://github.com/FFmpeg/FFmpeg.git $source
    if($LASTEXITCODE -ne 0){throw 'FFmpeg source fetch failed'}
    git -C $source config core.autocrlf false
    git -C $source checkout --detach $revision
    if($LASTEXITCODE -ne 0){throw 'FFmpeg source checkout failed'}
}
if((git -C $source rev-parse HEAD) -ne $revision){throw 'Unexpected FFmpeg source revision'}
$patch=Join-Path $root 'tools/hevc/patches/bitrate-limit-v6.patch'
foreach($relative in @('libavcodec/qsvenc.c','libavcodec/qsvenc.h','libavcodec/qsvenc_hevc.c','libavcodec/qsvenc_h264.c','libavcodec/libx264.c')){
    $file=Join-Path $source $relative
    [IO.File]::WriteAllText($file,(Get-Content -LiteralPath $file -Raw).Replace("`r`n","`n"))
}
git -C $source apply --reverse --check $patch 2>$null
if($LASTEXITCODE -ne 0){
    git -C $source apply --check $patch
    if($LASTEXITCODE -ne 0){throw 'FFmpeg patch does not apply cleanly'}
    git -C $source apply $patch
    if($LASTEXITCODE -ne 0){throw 'FFmpeg patch failed'}
}
$link=Join-Path $root 'artifacts/ffmpeg-v6-link'
New-Item -ItemType Directory -Force "$link/lib/pkgconfig" | Out-Null
$systemVpl=Join-Path $env:WINDIR 'System32/libvpl.dll'
if(-not(Test-Path -LiteralPath $systemVpl)){throw 'System Intel VPL dispatcher is required for this diagnostic build'}
& gendef - $systemVpl | Set-Content "$link/libvpl.def" -Encoding ASCII
if($LASTEXITCODE -ne 0){throw 'Cannot enumerate system VPL exports'}
& dlltool -d "$link/libvpl.def" -l "$link/lib/libvpl.dll.a" -D libvpl.dll
if($LASTEXITCODE -ne 0){throw 'Cannot build VPL import library'}
$prefix=$link.Replace('\','/')
$headers=(Join-Path $root 'artifacts/vendor-libvpl/api').Replace('\','/')
@"
prefix=$prefix
libdir=`${prefix}/lib
includedir=$headers
Name: vpl
Description: System Intel VPL import library for isolated diagnostics
Version: 2.17
Libs: -L`"`${libdir}`" -lvpl
Cflags: -I`"`${includedir}`" -I`"`${includedir}/vpl`"
"@ | Set-Content "$link/lib/pkgconfig/vpl.pc" -Encoding ASCII
$x264=Join-Path $root 'artifacts/vendor-x264-v6'
$x264Revision='0480cb05fa188d37ae87e8f4fd8f1aea3711f7ee'
if(-not(Test-Path "$x264/.git")){
    git -c core.autocrlf=false clone --no-checkout https://code.videolan.org/videolan/x264.git $x264
    if($LASTEXITCODE -ne 0){throw 'x264 clone failed'}
    git -C $x264 checkout --detach $x264Revision
    if($LASTEXITCODE -ne 0){throw 'x264 checkout failed'}
}
if((git -C $x264 rev-parse HEAD) -ne $x264Revision){throw 'x264 revision mismatch'}
& $bash "$PSScriptRoot/build-x264-diagnostic-v6.sh" $x264.Replace('\','/') $prefix > "$root/artifacts/x264-v6-build.log" 2>&1
if($LASTEXITCODE -ne 0){throw 'x264 build failed; see artifacts/x264-v6-build.log'}
$config=Join-Path $source 'ffbuild/config.mak'
if(-not(Test-Path -LiteralPath $config)){
    & $bash "$PSScriptRoot/configure-ffmpeg-comparison.sh" $source.Replace('\','/') "$prefix/lib/pkgconfig" > "$root/artifacts/ffmpeg-v6-configure.log" 2>&1
    if($LASTEXITCODE -ne 0){throw 'FFmpeg configure failed; inspect artifacts/ffmpeg-v6-configure.log'}
}
# GCC's static libatomic requires winpthreads. Resolve that dependency statically
# so the portable package does not rely on a compiler-runtime DLL in PATH.
$configText=Get-Content -LiteralPath $config -Raw
if(-not $configText.Contains('-latomic -Wl,-Bstatic -lwinpthread -Wl,-Bdynamic')){
    $configText=$configText.Replace('-latomic','-latomic -Wl,-Bstatic -lwinpthread -Wl,-Bdynamic')
    [IO.File]::WriteAllText($config,$configText.Replace("`r`n","`n"))
}
$makeScript=Join-Path $root 'artifacts/ffmpeg-v6-make.sh'
@'
set -e
cd "$1"
shell_path=$(cygpath -ms "$(command -v bash)")
mingw32-make -j8 "SHELL=$shell_path"
'@ | Set-Content $makeScript -Encoding ASCII
& $bash $makeScript $source.Replace('\','/') > "$root/artifacts/ffmpeg-v6-make.log" 2>&1
if($LASTEXITCODE -ne 0){throw 'FFmpeg compilation failed; inspect artifacts/ffmpeg-v6-make.log'}
$output=Join-Path $root 'artifacts/ffmpeg-diagnostics-v6/experiment'
New-Item -ItemType Directory -Force $output | Out-Null
Copy-Item "$source/libavcodec/avcodec-62.dll","$source/libavutil/avutil-60.dll" $output
Copy-Item "$source/COPYING.GPLv2" "$output/FFmpeg-LICENSE.txt"
Copy-Item $patch $output
Copy-Item "$PSScriptRoot/build-ffmpeg-bitrate-limit.ps1","$PSScriptRoot/configure-ffmpeg-comparison.sh","$PSScriptRoot/build-x264-diagnostic-v6.sh" $output
@"
ISOLATED DIAGNOSTIC BUILD, NOT THE UNMODIFIED BTBN BUILD.
Source: https://github.com/FFmpeg/FFmpeg/tree/$revision
Patch: bitrate-limit-v6.patch
Patch SHA256: $((Get-FileHash -LiteralPath $patch).Hash)
x264 source: https://code.videolan.org/videolan/x264/-/tree/0480cb05fa188d37ae87e8f4fd8f1aea3711f7ee
Changes: H264/HEVC diagnostic packet allocation floor; native SyncOperation error
propagation; native Query/Init/Reset negotiation and independent GetVideoParam
rate/CO2/CO3 readbacks at open/reset. Allocation option 0
preserves upstream size; v6 QSV uses8388608 (8MiB) without changing BRC.
All three encode paths use the same DLLs and build options;
do not attribute every difference from BtbN to the packet-allocation patch.
x264 reconfiguration logs record return status and public parameter readback.
HEVC/H264 QSV, libx264 encode and HEVC/H264 software decode enabled. GPL v2 or later.
System32/libvpl.dll is required; no Intel DLL is distributed or installed.
Build tools: GCC/WinLibs, NASM, Git Bash, mingw32-make, pkgconf, dlltool, gendef.
Build recipes are included; Intel headers are pinned by the parent build script.
"@ | Set-Content "$output/BUILD-NOTES.txt" -Encoding UTF8
Write-Host 'Isolated FFmpeg diagnostic libraries built.'
