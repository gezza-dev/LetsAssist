$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$out=Join-Path $root 'artifacts/LetsAssist-HEVC-MacBook-Diagnostics-v1'
$base=Join-Path $root 'artifacts/vendor-ffmpeg/ffmpeg-n8.1.2-51-g7ba069f4f1-win64-lgpl-shared-8.1'
$runtime=Join-Path $root 'artifacts/LetsAssist-0.3.227-ffmpeg'
New-Item -ItemType Directory -Force "$out/sources","$out/Reports"|Out-Null
& g++ -std=c++17 -O2 -static "-I$base/include" "$root/tools/hevc-macbook/Probe.cpp" "-L$base/lib" -lavcodec -lavutil -o "$out/HEVCProbe.exe"
if($LASTEXITCODE -ne 0){throw 'Diagnostic compilation failed'}
$manifest=Get-Content "$runtime/package-manifest.json" -Raw|ConvertFrom-Json
foreach($name in @('avcodec-62.dll','avutil-60.dll','libvpl.dll')){
 $f="$runtime/ffmpeg/$name"
 if((Get-FileHash $f).Hash -ne ($manifest|Where-Object name -eq "ffmpeg/$name").sha256){throw 'Runtime hash mismatch'}
 Copy-Item $f $out
}
Copy-Item "$root/tools/hevc-macbook/Run-Diagnostics.cmd","$root/tools/hevc-macbook/Run-Diagnostics.ps1","$root/tools/hevc-macbook/README.txt" $out
Copy-Item "$runtime/sources/*" "$out/sources"
Copy-Item "$root/tools/hevc-macbook/Probe.cpp","$root/tools/hevc-macbook/Run-Diagnostics.ps1",$PSCommandPath "$out/sources"
$files=@('HEVCProbe.exe','avcodec-62.dll','avutil-60.dll','libvpl.dll','Run-Diagnostics.cmd','Run-Diagnostics.ps1','README.txt')
$files+=Get-ChildItem "$out/sources" -File|ForEach-Object {'sources/'+$_.Name}
$files|ForEach-Object {[ordered]@{name=$_;sha256=(Get-FileHash "$out/$_").Hash}}|ConvertTo-Json|Set-Content "$out/package-manifest.json"
$files+='package-manifest.json'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$stream=[IO.File]::Open("$out.zip",[IO.FileMode]::Create)
$zip=[IO.Compression.ZipArchive]::new($stream,[IO.Compression.ZipArchiveMode]::Create)
try{foreach($f in $files){$null=[IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip,"$out/$f",$f)}}finally{$zip.Dispose();$stream.Dispose()}
Write-Host "Diagnostic package: $out.zip"
