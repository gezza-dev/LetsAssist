param()
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
# Official stable source, independent of historical diagnostic packages.
$version='9.0.2'
$archive=Join-Path $root "artifacts/video-dependencies/ffmpeg-$version.tar.xz"
$expected='8C3850283EB25FA026482078A04051E0BE17347B09EF81A0849BEC15A96E002E'
New-Item -ItemType Directory -Force (Split-Path $archive)|Out-Null
if(-not(Test-Path $archive)){Invoke-WebRequest "https://ffmpeg.org/releases/ffmpeg-$version.tar.xz" -OutFile $archive}
if((Get-FileHash $archive -Algorithm SHA256).Hash -ne $expected){throw 'Official FFmpeg source checksum mismatch'}
$source=Join-Path $root 'artifacts/ffmpeg-source-windows-9.0.2'
if(-not(Test-Path "$source/configure")){
 New-Item -ItemType Directory -Force $source|Out-Null
 & tar -xf $archive --strip-components=1 -C $source
 if($LASTEXITCODE -ne 0){throw 'Source extraction failed'}
}
if((Get-Content "$source/VERSION" -Raw).Trim() -ne $version){throw 'Unexpected FFmpeg version'}
$bash=Join-Path ${env:ProgramFiles} 'Git/bin/bash.exe'
if(-not(Test-Path "$source/.git")){
 git -C $source init -q
 if($LASTEXITCODE -ne 0){throw 'Cannot isolate vendor patch root'}
}
$patch=Join-Path $root 'tools/hevc/patches/bitrate-limit-v6.patch'
if((Get-FileHash $patch).Hash -ne '11FC0ED0600F01F2EE32A1060B4ACE0F8B845A8C3501D473C9988B9EEF0AE299'){throw 'v6 patch changed'}
git -C $source apply --reverse --check $patch 2>$null
if($LASTEXITCODE -ne 0){
 git -C $source apply --check $patch
 if($LASTEXITCODE -ne 0){throw 'v6 patch check failed'}
 git -C $source apply $patch
 if($LASTEXITCODE -ne 0){throw 'v6 patch application failed'}
}
if(-not(Select-String -LiteralPath "$source/libavcodec/qsvenc.c" -SimpleMatch 'LetsAssist AVC limit')){throw 'Native v6 diagnostics patch missing'}
& "$PSScriptRoot/prepare-vendor-headers.ps1"
& "$PSScriptRoot/patch-ffmpeg-multivendor.ps1" -Source $source
# Keep the pinned x264 and private VPL dependencies; never use a system DLL.
& "$PSScriptRoot/build-private-vpl.ps1"
$linkRoot=Join-Path $root 'artifacts/ffmpeg-9-link'
$link=Join-Path $linkRoot 'lib/pkgconfig'
New-Item -ItemType Directory -Force $link|Out-Null
Copy-Item "$root/artifacts/vpl-dispatcher-227/libvpl.dll.a" "$linkRoot/lib"
$headers=(Join-Path $root 'artifacts/vendor-libvpl/api').Replace('\','/')
$prefix=$linkRoot.Replace('\','/')
@"
prefix=$prefix
libdir=`${prefix}/lib
includedir=$headers
Name: vpl
Description: Private pinned VPL dispatcher
Version: 2.17
Libs: -L`"`${libdir}`" -lvpl
Cflags: -I`"`${includedir}`" -I`"`${includedir}/vpl`"
"@ | Set-Content "$link/vpl.pc" -Encoding ASCII
$x264=Join-Path $root 'artifacts/vendor-x264-v6'
$revision='0480cb05fa188d37ae87e8f4fd8f1aea3711f7ee'
if(-not(Test-Path "$x264/.git")){
 git -c core.autocrlf=false clone --no-checkout https://code.videolan.org/videolan/x264.git $x264
 if($LASTEXITCODE -ne 0){throw 'x264 source download failed'}
 git -C $x264 checkout --detach $revision
 if($LASTEXITCODE -ne 0){throw 'x264 checkout failed'}
}
if((git -C $x264 rev-parse HEAD) -ne $revision){throw 'Unexpected x264 revision'}
& $bash "$PSScriptRoot/build-x264-diagnostic-v6.sh" $x264.Replace('\','/') $prefix
if($LASTEXITCODE -ne 0){throw 'x264 build failed'}
if(Test-Path "$source/ffbuild/config.mak"){
 & $bash "$PSScriptRoot/make-ffmpeg-decoder.sh" $source.Replace('\','/') distclean
 if($LASTEXITCODE -ne 0){throw 'FFmpeg clean configuration failed'}
}
& $bash "$PSScriptRoot/configure-ffmpeg-decoder.sh" $source.Replace('\','/') $link.Replace('\','/') (Join-Path $root 'artifacts/vendor-encoder-headers').Replace('\','/') > "$root/artifacts/ffmpeg-decoder-configure.log" 2>&1
if($LASTEXITCODE -ne 0){throw 'FFmpeg decoder configure failed'}
$config="$source/ffbuild/config.mak"
$s=(Get-Content $config -Raw).Replace('-latomic','-latomic -Wl,-Bstatic -lwinpthread -Wl,-Bdynamic')
[IO.File]::WriteAllText($config,$s.Replace("`r`n","`n"))
& $bash "$PSScriptRoot/make-ffmpeg-decoder.sh" $source.Replace('\','/') > "$root/artifacts/ffmpeg-decoder-make.log" 2>&1
if($LASTEXITCODE -ne 0){throw 'FFmpeg decoder compilation failed'}
$out=Join-Path $root 'artifacts/ffmpeg-decoder-libraries-9.0.2'
New-Item -ItemType Directory -Force $out|Out-Null
Copy-Item "$source/libavcodec/avcodec-63.dll","$source/libavutil/avutil-61.dll" $out
@('avcodec-63.dll','avutil-61.dll')|ForEach-Object {[ordered]@{name=$_;sha256=(Get-FileHash "$out/$_").Hash}}|ConvertTo-Json|Set-Content "$out/manifest.json"
Write-Host 'FFmpeg libraries built with QSV, AMF, NVENC, x264 and D3D11VA; v6 plus multivendor bitrate patches.'
