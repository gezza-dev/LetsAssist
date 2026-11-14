$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$source=Join-Path $root 'artifacts/vendor-libvpl'
$revision='674d015bcb294bc39fa276e99a652ea045423e82'
if(-not(Test-Path "$source/.git")){
 git clone https://github.com/intel/libvpl.git $source
 if($LASTEXITCODE -ne 0){throw 'VPL source clone failed'}
 git -C $source checkout --detach $revision
 if($LASTEXITCODE -ne 0){throw 'VPL revision checkout failed'}
}
if((git -C $source rev-parse HEAD) -ne $revision){throw 'Unexpected VPL revision'}
if(git -C $source status --porcelain --untracked-files=no){throw 'Modified VPL sources'}
$build=Join-Path $root 'artifacts/vpl-dispatcher-227'
$out=Join-Path $root 'artifacts/ffmpeg-integration-227'
New-Item -ItemType Directory -Force "$out/ffmpeg"|Out-Null
& cmake -S $source -B $build -G Ninja -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=ON -DBUILD_TESTS=OFF -DBUILD_EXAMPLES=OFF '-DCMAKE_SHARED_LINKER_FLAGS=-static' > "$out/vpl-configure.log" 2>&1
if($LASTEXITCODE -ne 0){throw 'Private VPL configure failed'}
& cmake --build $build -j 4 > "$out/vpl-build.log" 2>&1
if($LASTEXITCODE -ne 0){throw 'Private VPL build failed'}
$imports=@(& objdump -p "$build/libvpl.dll"|Select-String 'DLL Name:'|ForEach-Object {($_.Line -split 'DLL Name:')[1].Trim()})
if($LASTEXITCODE -ne 0 -or $imports.Count -eq 0){throw 'Cannot audit VPL imports'}
foreach($name in $imports){
 if($name -notmatch '^(ADVAPI32|KERNEL32|ole32)\.dll$' -and $name -notmatch '^api-ms-win-crt-.*\.dll$'){throw "Unexpected private VPL dependency: $name"}
}
Copy-Item "$build/libvpl.dll" "$out/ffmpeg"
& git -C $source archive --format=tar.gz "--output=$out/libvpl-source.tar.gz" $revision
if($LASTEXITCODE -ne 0){throw 'VPL source archive failed'}
Copy-Item "$source/LICENSE" "$out/Intel-VPL-LICENSE.txt"
[ordered]@{revision=$revision;sha256=(Get-FileHash "$out/ffmpeg/libvpl.dll").Hash;imports=$imports}|ConvertTo-Json|Set-Content "$out/vpl-manifest.json"
