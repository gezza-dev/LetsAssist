param()
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$vendor=Join-Path $root 'artifacts/vendor-libvpl'
$revision='674d015bcb294bc39fa276e99a652ea045423e82'
if(-not (Test-Path "$vendor/.git")) {
    git clone --no-checkout https://github.com/intel/libvpl.git $vendor
    if($LASTEXITCODE -ne 0){throw 'Cannot fetch official VPL headers'}
    git -C $vendor checkout --detach $revision
    if($LASTEXITCODE -ne 0){throw 'Cannot select pinned VPL headers'}
}
if((git -C $vendor rev-parse HEAD) -ne $revision){throw "VPL headers must be at $revision"}
$output=Join-Path $root 'artifacts/vpl-diagnostics'
New-Item -ItemType Directory -Force $output | Out-Null
& g++ -std=c++17 -O2 -static "-I$vendor/api" "$root/tools/hevc/VplProbe.cpp" -o "$output/VplProbe.exe"
if($LASTEXITCODE -ne 0){throw 'VPL probe build failed'}
& "$PSScriptRoot/build-hevc-diagnostics.ps1"
Copy-Item "$root/artifacts/hevc-diagnostics/HevcProbe.exe","$root/artifacts/hevc-diagnostics/H264ControlProbe.exe" $output
Copy-Item "$root/tools/hevc/Run-VPL-Diagnostics.ps1","$root/tools/hevc/Run-VPL-Diagnostics.cmd" $output
Copy-Item "$root/tools/hevc/VPL-README.txt" "$output/README.txt"
Copy-Item "$vendor/LICENSE" "$output/Intel-VPL-LICENSE.txt"
$packageFiles=@('VplProbe.exe','HevcProbe.exe','H264ControlProbe.exe','Run-VPL-Diagnostics.ps1','Run-VPL-Diagnostics.cmd','README.txt','Intel-VPL-LICENSE.txt')
Compress-Archive -LiteralPath @($packageFiles | ForEach-Object { Join-Path $output $_ }) -DestinationPath "$root/artifacts/LetsAssist-VPL-Diagnostics-v4.zip" -Force
Write-Host "VPL v4 package: $root/artifacts/LetsAssist-VPL-Diagnostics-v4.zip"
