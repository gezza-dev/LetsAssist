$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$fixture=Join-Path $root 'artifacts/portable-fixture-runtime'
New-Item -ItemType Directory -Force "$fixture/ffmpeg"|Out-Null
$release=Join-Path $root 'artifacts/LetsAssist-0.5.1'
Copy-Item "$release/*.dll" $fixture
Copy-Item "$release/cloudflared.exe" $fixture
Copy-Item "$release/ffmpeg/*.dll" "$fixture/ffmpeg"
& g++ -O2 -static -municode -mwindows "$root/tests/PortableChild.cpp" -lshell32 -o "$fixture/LetsAssist.exe"
if($LASTEXITCODE -ne 0){throw 'Fixture build failed'}
$manifest=Get-Content "$release/package-manifest.json" -Raw|ConvertFrom-Json
($manifest|Where-Object name -eq 'LetsAssist.exe').sha256=(Get-FileHash "$fixture/LetsAssist.exe").Hash
$manifest|ConvertTo-Json|Set-Content "$fixture/package-manifest.json"
& "$PSScriptRoot/package-portable.ps1" -RuntimeDirectory $fixture -OutputName 'portable-fixture'
$exe=Join-Path $root 'artifacts/portable-fixture.exe'
$meta=Get-Content "$root/artifacts/portable-fixture-build/manifest.json" -Raw|ConvertFrom-Json
$cache=[IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA ('LetsAssist/Portable/'+$meta.cacheDirectory)))
$allowed=[IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'LetsAssist/Portable/'))
if(-not $cache.StartsWith($allowed,[StringComparison]::OrdinalIgnoreCase)){throw 'Unsafe test cache'}
function RunExtract {
 $p=Start-Process $exe -ArgumentList '--portable-extract-only' -PassThru -WindowStyle Hidden
 $null=$p.Handle;if(-not $p.WaitForExit(60000)){throw 'Extraction timeout'};return $p.ExitCode
}
if((RunExtract) -ne 0){throw 'Initial extraction failed'}
foreach($e in $meta.files){if((Get-FileHash "$cache/$($e.name)").Hash -ne $e.sha256){throw 'Extracted hash mismatch'}}
$time=(Get-Item "$cache/LetsAssist.exe").LastWriteTimeUtc
if((RunExtract) -ne 0 -or (Get-Item "$cache/LetsAssist.exe").LastWriteTimeUtc -ne $time){throw 'Cache was not reused'}
[IO.File]::WriteAllBytes("$cache/ffmpeg/letsassist_ffmpeg.dll",[byte[]](1,2,3))
if((RunExtract) -ne 0){throw 'Repair failed'}
if((Get-FileHash "$cache/ffmpeg/letsassist_ffmpeg.dll").Hash -ne ($meta.files|Where-Object name -eq 'ffmpeg/letsassist_ffmpeg.dll').sha256){throw 'Repair hash mismatch'}
$processes=1..2|ForEach-Object { $p=Start-Process $exe -ArgumentList '--portable-extract-only' -PassThru -WindowStyle Hidden;$null=$p.Handle;$p }
foreach($p in $processes){if(-not $p.WaitForExit(60000) -or $p.ExitCode -ne 0){throw 'Concurrent launch failed'}}
# A harmless child checks argument quoting, working directory, waiting and exit code.
$report=Join-Path $root 'artifacts/portable-child-result.txt'
$p=Start-Process $exe -ArgumentList ('"'+$report+'" "space and \"quote\"" "tail\\"') -PassThru -WindowStyle Hidden
$null=$p.Handle;if(-not $p.WaitForExit(60000) -or $p.ExitCode -ne 23){throw 'Child launch/exit failed'}
$actual=[Text.Encoding]::Unicode.GetString([IO.File]::ReadAllBytes($report))
if($actual -ne ($cache+"`n"+'space and "quote"'+"`n"+'tail\')){throw 'Arguments or working directory changed'}
# Reject a directory junction instead of following it. Both locations are private test paths.
Rename-Item -LiteralPath "$cache/ffmpeg" -NewName 'ffmpeg.saved'
try{
 $null=New-Item -ItemType Junction -Path "$cache/ffmpeg" -Target "$fixture/ffmpeg"
 if((RunExtract) -eq 0){throw 'Unsafe junction accepted'}
}finally{
 if(Test-Path -LiteralPath "$cache/ffmpeg"){[IO.Directory]::Delete("$cache/ffmpeg")}
 Rename-Item -LiteralPath "$cache/ffmpeg.saved" -NewName 'ffmpeg'
}
Write-Host 'PASS extraction, SHA-256, cache reuse, repair, concurrent launches, child arguments/working directory/exit and junction rejection'
