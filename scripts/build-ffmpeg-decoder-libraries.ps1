param()
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$validated=Join-Path $root 'artifacts/ffmpeg-validation/v6 shipped archive'
$manifest=Get-Content "$validated/package-manifest.json" -Raw|ConvertFrom-Json
$archive='experiment/ffmpeg-source.tar.gz'
if((Get-FileHash "$validated/$archive").Hash -ne ($manifest|Where-Object name -eq $archive).sha256){throw 'Validated source archive changed'}
$source=Join-Path $root 'artifacts/ffmpeg-source-multivendor-229'
if(-not(Test-Path "$source/configure")){
 New-Item -ItemType Directory -Force $source|Out-Null
 & tar -xzf "$validated/$archive" -C $source
 if($LASTEXITCODE -ne 0){throw 'Source extraction failed'}
}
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
$link=Join-Path $root 'artifacts/ffmpeg-v6-link/lib/pkgconfig'
if(-not(Test-Path "$link/vpl.pc") -or -not(Test-Path "$link/x264.pc")){throw 'Pinned v6 VPL/x264 build dependencies are required'}
& $bash "$PSScriptRoot/configure-ffmpeg-decoder.sh" $source.Replace('\','/') $link.Replace('\','/') (Join-Path $root 'artifacts/vendor-encoder-headers').Replace('\','/') > "$root/artifacts/ffmpeg-decoder-configure.log" 2>&1
if($LASTEXITCODE -ne 0){throw 'FFmpeg decoder configure failed'}
$config="$source/ffbuild/config.mak"
$s=(Get-Content $config -Raw).Replace('-latomic','-latomic -Wl,-Bstatic -lwinpthread -Wl,-Bdynamic')
[IO.File]::WriteAllText($config,$s.Replace("`r`n","`n"))
& $bash "$PSScriptRoot/make-ffmpeg-decoder.sh" $source.Replace('\','/') > "$root/artifacts/ffmpeg-decoder-make.log" 2>&1
if($LASTEXITCODE -ne 0){throw 'FFmpeg decoder compilation failed'}
$out=Join-Path $root 'artifacts/ffmpeg-decoder-libraries-229'
New-Item -ItemType Directory -Force $out|Out-Null
Copy-Item "$source/libavcodec/avcodec-62.dll","$source/libavutil/avutil-60.dll" $out
@('avcodec-62.dll','avutil-60.dll')|ForEach-Object {[ordered]@{name=$_;sha256=(Get-FileHash "$out/$_").Hash}}|ConvertTo-Json|Set-Content "$out/manifest.json"
Write-Host 'FFmpeg libraries built with QSV, AMF, NVENC, x264 and D3D11VA; v6 plus multivendor bitrate patches.'
