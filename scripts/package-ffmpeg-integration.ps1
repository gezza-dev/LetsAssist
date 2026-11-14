param([switch]$ReuseValidatedCodec, [switch]$ReuseValidatedApp, [string]$ArtifactLabel='', [string]$DependencyRoot='')
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
if(-not $ReuseValidatedCodec){& "$PSScriptRoot/build-ffmpeg-integration.ps1"}
if(-not $DependencyRoot){$DependencyRoot=Join-Path $root 'artifacts'}
$codecWork=Join-Path $DependencyRoot 'ffmpeg-integration-229'
if($ArtifactLabel -and $ArtifactLabel -notmatch '^[A-Za-z0-9.-]+$'){throw 'Invalid artifact label'}
$version=[regex]::Match([IO.File]::ReadAllText("$root/src/common/LetsAssistVersion.pas"),"LETSASSIST_VERSION\s*=\s*'([^']+)'").Groups[1].Value
if(-not $version){throw 'Application version not found'}
$releaseName="LetsAssist-$version"
$workName="release-$version"
if($ArtifactLabel){$releaseName+='-'+$ArtifactLabel;$workName+='-'+$ArtifactLabel}
$work=Join-Path $root "artifacts/$workName"
if(-not $ReuseValidatedCodec){& "$PSScriptRoot/build-private-vpl.ps1"}
$stage=Join-Path $work 'app-source'
New-Item -ItemType Directory -Force "$stage/src"|Out-Null
robocopy "$root/src" "$stage/src" /E /R:0 /W:0 /NFL /NDL /NJH /NJS /NP
if($LASTEXITCODE -ge 8){throw 'Isolated source staging failed'}
if(-not $ReuseValidatedApp){
 & C:/lazarus/lazbuild.exe -B --build-mode=Release "$stage/src/gui/LetsAssist.lpi" > "$work/app-build.log" 2>&1
 if($LASTEXITCODE -ne 0){throw 'Isolated application build failed'}
}else{
 $validatedApp=Join-Path $root 'artifacts/LetsAssist-0.3.228-ffmpeg'
 $appManifest=Get-Content "$validatedApp/package-manifest.json" -Raw|ConvertFrom-Json
 if((Get-FileHash "$stage/artifacts/bin/LetsAssist.exe").Hash -ne ($appManifest|Where-Object name -eq 'LetsAssist.exe').sha256){throw 'Validated application changed'}
}
$out=Join-Path $root "artifacts/$releaseName"
New-Item -ItemType Directory -Force $out,"$out/ffmpeg","$out/sources"|Out-Null
Copy-Item "$stage/artifacts/bin/LetsAssist.exe" $out
& "$PSScriptRoot/build-tailcat.ps1" -OutputPath (Join-Path $out 'letsassist-tailcat.exe')
Copy-Item "$root/native/tailcat/licenses/*.txt" "$out/sources"
foreach($name in @('letsassist_crypto.dll','LetsAssistNetBird.dll','msquic.dll','msquic-openssl.dll')){
 Copy-Item "$root/artifacts/bin/$name" $out
}
$codecManifest=Get-Content "$codecWork/runtime-manifest.json" -Raw|ConvertFrom-Json
foreach($entry in $codecManifest){
 $source=Join-Path $codecWork $entry.name
 if((Get-FileHash $source).Hash -ne $entry.sha256){throw 'Tested codec changed'}
 Copy-Item $source "$out/ffmpeg"
}
Copy-Item "$DependencyRoot/ffmpeg-integration-227/ffmpeg/libvpl.dll" "$out/ffmpeg"
Copy-Item "$DependencyRoot/ffmpeg-integration-227/libvpl-source.tar.gz","$DependencyRoot/ffmpeg-integration-227/Intel-VPL-LICENSE.txt" "$out/sources"
& "$PSScriptRoot/collect-crypto-licenses.ps1" -OutputPath "$out/sources/CRYPTO-DEPENDENCIES.txt"
Copy-Item "$root/tools/ffmpeg/Start-LetsAssist-Auto.cmd","$root/tools/ffmpeg/Start-LetsAssist-x264.cmd","$root/tools/ffmpeg/Start-LetsAssist-HEVC.cmd","$root/tools/ffmpeg/Start-LetsAssist-FFmpeg.cmd","$root/tools/ffmpeg/Start-LetsAssist-Standard.cmd","$root/tools/ffmpeg/README.txt","$root/LICENSE","$root/THIRD_PARTY_NOTICES.md" $out
Copy-Item "$DependencyRoot/video-dependencies/ffmpeg-9.0.2.tar.xz" "$out/sources"
& git -C "$DependencyRoot/vendor-x264-v6" archive --format=tar.gz "--output=$out/sources/x264-source.tar.gz" 0480cb05fa188d37ae87e8f4fd8f1aea3711f7ee
if($LASTEXITCODE -ne 0){throw 'x264 source archive failed'}
Copy-Item "$DependencyRoot/vendor-x264-v6/COPYING" "$out/sources/x264-LICENSE.txt"
Copy-Item "$root/tools/hevc/patches/bitrate-limit-v6.patch" "$out/sources"
Copy-Item "$DependencyRoot/ffmpeg-source-windows-9.0.2/COPYING.GPLv2" "$out/sources/FFmpeg-LICENSE.txt"
Copy-Item "$DependencyRoot/ffmpeg-source-windows-9.0.2/COPYING.GPLv3" "$out/sources/GPLv3.txt"
@'
FFmpeg 9.0.2 official release, SHA256:
8c3850283eb25fa026482078a04051e0be17347b09ef81a0849bec15a96e002e
Reproduction: build-ffmpeg-decoder-libraries.ps1, bitrate-limit-v6.patch,
patch-ffmpeg-multivendor.ps1 and configure-ffmpeg-decoder.sh, included in
letsassist-source.tar.gz. Private VPL and pinned x264 are unchanged.
Encoding fallback: H.265 hardware -> H.264 hardware -> H.264 x264 software.
Native FFmpeg H.264 and HEVC software decoders; no x265 dependency.
'@ | Set-Content "$out/sources/BUILD-NOTES.txt" -Encoding UTF8
# Include current release source and native macOS changes, but never private
# handoffs, ignored credentials/builds or the separate untracked static lab.
$sourceFiles=@(& git -C $root -c core.quotepath=false ls-files --cached --others --exclude-standard -- src scripts tests tools languages native docs LICENSE THIRD_PARTY_NOTICES.md)
if($LASTEXITCODE -ne 0){throw 'Source file enumeration failed'}
$sourceFiles=@($sourceFiles|Where-Object {$_ -notlike 'tools/windows-static-lab/*' -and $_ -notmatch '(?i)handoff|REGISTRO_TEST_LOCALE'})
[IO.File]::WriteAllLines("$work/source-files.txt",$sourceFiles,[Text.UTF8Encoding]::new($false))
& tar -czf "$out/sources/letsassist-source.tar.gz" -C $root -T "$work/source-files.txt"
if($LASTEXITCODE -ne 0){throw 'Project source archive failed'}
Copy-Item "$DependencyRoot/vendor-amf-1.5.2/LICENSE.txt" "$out/sources/AMF-LICENSE.txt"
Copy-Item "$DependencyRoot/vendor-nv-codec-12.0/README" "$out/sources/NV-CODEC-README.txt"
& tar -czf "$out/sources/encoder-headers.tar.gz" -C "$DependencyRoot/vendor-encoder-headers" include lib
if($LASTEXITCODE -ne 0){throw 'Header source archive failed'}
Add-Content "$out/sources/BUILD-NOTES.txt" -Value '0.6.3: also run scripts/patch-ffmpeg-multivendor.ps1 after the v6 patch; configure includes AMF/NVENC with the pinned headers supplied in encoder-headers.tar.gz. Full reproduction: scripts/build-ffmpeg-decoder-libraries.ps1, prepare-vendor-headers.ps1 and configure-ffmpeg-decoder.sh. AMF v1.5.2 (eadd00804d5f7e5cd8c85d540073198312870776), nv-codec-headers n12.0.16.1 (451da99614412a7f9526ef301a5ee0c7a6f9ad76).'
$files=@('LetsAssist.exe','letsassist-tailcat.exe','letsassist_crypto.dll','LetsAssistNetBird.dll','msquic.dll','msquic-openssl.dll','Start-LetsAssist-Auto.cmd','Start-LetsAssist-x264.cmd','Start-LetsAssist-HEVC.cmd','Start-LetsAssist-FFmpeg.cmd','Start-LetsAssist-Standard.cmd','README.txt','LICENSE','THIRD_PARTY_NOTICES.md','ffmpeg/libvpl.dll','ffmpeg/letsassist_ffmpeg.dll','ffmpeg/avcodec-63.dll','ffmpeg/avutil-61.dll','sources/libvpl-source.tar.gz','sources/ffmpeg-9.0.2.tar.xz','sources/x264-source.tar.gz','sources/bitrate-limit-v6.patch','sources/FFmpeg-LICENSE.txt','sources/x264-LICENSE.txt','sources/BUILD-NOTES.txt','sources/GPLv3.txt','sources/Intel-VPL-LICENSE.txt','sources/letsassist-source.tar.gz','sources/AMF-LICENSE.txt','sources/NV-CODEC-README.txt','sources/encoder-headers.tar.gz')
Copy-Item "$root/tools/proxy/Start-LetsAssist-Proxy.cmd","$root/tools/proxy/Start-LetsAssist-Without-Proxy.cmd","$root/tools/proxy/README-PROXY.txt" $out
$files+=@('sources/Tailcat.txt','sources/Tailscale.txt')
$files+=@('Start-LetsAssist-Proxy.cmd','Start-LetsAssist-Without-Proxy.cmd','README-PROXY.txt')
Copy-Item "$root/tools/proxy/Proxy-Test-Firewall.ps1","$root/tools/proxy/TEST-PROXY-STRICT.txt" $out
$files+=@('Proxy-Test-Firewall.ps1','TEST-PROXY-STRICT.txt')
Copy-Item "$root/tools/proxy/TEST-PAC.txt" $out
$files+='TEST-PAC.txt'
Copy-Item "$root/tools/proxy/TEST-WPAD.txt","$root/tools/proxy/WPAD-Diagnostics.ps1" $out
$files+=@('TEST-WPAD.txt','WPAD-Diagnostics.ps1')
Copy-Item "$root/tools/proxy/TEST-PROXY-AUTH.txt" $out
$files+='TEST-PROXY-AUTH.txt'
Copy-Item "$root/tools/proxy/TEST-PROXY-TYPES.txt" $out
$files+='TEST-PROXY-TYPES.txt'
Copy-Item "$root/tools/proxy/TEST-PROXY-LIVE.txt" $out
$files+='TEST-PROXY-LIVE.txt'
Copy-Item "$root/tools/proxy/TEST-SYSTEM-PROXY-AUTH.txt" $out
$files+='TEST-SYSTEM-PROXY-AUTH.txt'
Copy-Item "$root/tools/rendezvous/Start-LetsAssist-Ntfy-Test.cmd" $out
Copy-Item "$root/docs/release-$version.md" "$out/RELEASE-NOTES.md"
$files+=@('sources/CRYPTO-DEPENDENCIES.txt','Start-LetsAssist-Ntfy-Test.cmd','RELEASE-NOTES.md')
if($ArtifactLabel -like 'lan-id-*'){
 Copy-Item "$root/docs/lan-id-preview.md" "$out/LAN-ID-PREVIEW.md"
 $files+='LAN-ID-PREVIEW.md'
}
$files|ForEach-Object {[ordered]@{name=$_;sha256=(Get-FileHash -LiteralPath (Join-Path $out $_)).Hash}}|ConvertTo-Json|Set-Content "$out/package-manifest.json" -Encoding UTF8
$files+='package-manifest.json'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zipPath=Join-Path $root "artifacts/$releaseName.zip"
$stream=[IO.File]::Open($zipPath,[IO.FileMode]::Create)
$zip=[IO.Compression.ZipArchive]::new($stream,[IO.Compression.ZipArchiveMode]::Create)
try{foreach($file in $files){$null=[IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip,(Join-Path $out $file),$file)}}finally{$zip.Dispose();$stream.Dispose()}
$bin=Join-Path $root 'artifacts/bin'
New-Item -ItemType Directory -Force "$bin/ffmpeg"|Out-Null
foreach($name in @('LetsAssist.exe','letsassist-tailcat.exe','letsassist_crypto.dll','LetsAssistNetBird.dll','msquic.dll','msquic-openssl.dll','ffmpeg/libvpl.dll','ffmpeg/letsassist_ffmpeg.dll','ffmpeg/avcodec-63.dll','ffmpeg/avutil-61.dll')){
 Copy-Item (Join-Path $out $name) (Join-Path $bin $name)
}
Write-Host "Release package: $zipPath; runtime: $bin"
