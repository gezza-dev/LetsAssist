$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$out=Join-Path $root 'artifacts/LetsAssist-HEVC-Auto-Diagnostics-v3'
$work=Join-Path $root 'artifacts/hevc-auto-v3-build'
$base=Join-Path $root 'artifacts/vendor-ffmpeg/ffmpeg-n8.1.2-51-g7ba069f4f1-win64-lgpl-shared-8.1'
$runtime=Join-Path $root 'artifacts/LetsAssist-0.3.227-ffmpeg'
New-Item -ItemType Directory -Force "$out/ffmpeg","$out/sources","$out/Reports","$work/units"|Out-Null
# Diagnostic-only copies: application sources and tested application DLLs stay intact.
$cpp=Get-Content "$root/src/video/ffmpeg/letsassist_ffmpeg.cpp" -Raw
if(([regex]::Matches($cpp,'option\(c,"low_power","1"\);')).Count -ne 1){throw 'Unexpected encoder source'}
$cpp=$cpp.Replace('option(c,"low_power","1");','option(c,"low_power",hevc?"-1":"1");')
$cpp=$cpp.Replace('    la_ffmpeg_decoder_log_line(level,format,args);', '    va_list copy; va_copy(copy,args); vfprintf(stderr,format,copy); va_end(copy);'+"`n"+'    la_ffmpeg_decoder_log_line(level,format,args);')
[IO.File]::WriteAllText("$work/letsassist_ffmpeg.cpp",$cpp)
Copy-Item "$root/src/video/ffmpeg/letsassist_ffmpeg_decoder.cpp","$root/src/video/ffmpeg/letsassist_ffmpeg.h" $work
& g++ -std=c++17 -O2 -shared -static -Wall -Wextra "-I$base/include" "$work/letsassist_ffmpeg.cpp" "$work/letsassist_ffmpeg_decoder.cpp" "-L$base/lib" -lavcodec -lavutil -o "$out/ffmpeg/letsassist_ffmpeg.dll"
if($LASTEXITCODE -ne 0){throw 'Diagnostic bridge build failed'}
$test=Get-Content "$root/tests/FFmpegH264IntegrationTests.lpr" -Raw
$pos=$test.LastIndexOf("begin`r`n  try")
if($pos -lt 0){$pos=$test.LastIndexOf("begin`n  try")}
if($pos -lt 0){throw 'Test entry point not found'}
$test=$test.Substring(0,$pos)+@'
begin
  try
    Require((ParamCount=3) and (TestCodec=vcHevc),'Expected HEVC mode width height');
    WriteLn('Diagnostic HEVC low_power=-1; 90 synthetic frames, bitrate 2 -> 1 -> 4 Mbps');
    if ParamStr(1)='--hevc-memory' then
      RunCase(StrToInt(ParamStr(2)),StrToInt(ParamStr(3)),False,False,False)
    else
      RunCase(StrToInt(ParamStr(2)),StrToInt(ParamStr(3)),True,False,True);
    WriteLn('RESULT=PASS');
  except on E: Exception do begin WriteLn('RESULT=FAIL ',E.ClassName,': ',E.Message);Halt(1);end;end;
end.
'@
[IO.File]::WriteAllText("$work/HEVCGpuProbe.lpr",$test)
& C:/lazarus/fpc/3.2.2/bin/x86_64-win64/fpc.exe -B -Mobjfpc -Sh "-Fu$root/src/video" "-Fu$root/src/capture" "-Fu$root/src/platform/windows" "-Fu$root/src/common" "-FU$work/units" "-FE$out" "$work/HEVCGpuProbe.lpr" > "$work/build.log" 2>&1
if($LASTEXITCODE -ne 0){throw 'Diagnostic Pascal build failed'}
$manifest=Get-Content "$runtime/package-manifest.json" -Raw|ConvertFrom-Json
foreach($name in @('avcodec-62.dll','avutil-60.dll','libvpl.dll')){
 $f="$runtime/ffmpeg/$name"
 if((Get-FileHash $f).Hash -ne ($manifest|Where-Object name -eq "ffmpeg/$name").sha256){throw 'Runtime hash mismatch'}
 Copy-Item $f "$out/ffmpeg"
}
Copy-Item "$root/tools/hevc-macbook/Run-Diagnostics.cmd" $out
$runner=Get-Content "$root/tools/hevc-macbook/Run-Diagnostics.ps1" -Raw
$start=$runner.IndexOf('$cases=@(');$end=$runner.IndexOf('$results=@()',$start)
$cases=@'
$cases=@(
 @('memory-control','--hevc-memory 640 360'),
 @('gpu-1080p','--hevc-gpu 1920 1080'),
 @('gpu-2304x1440','--hevc-gpu 2304 1440'),
 @('gpu-2560x1440','--hevc-gpu 2560 1440'),
 @('gpu-2304x1440-software-decoder','--hevc-software 2304 1440'),
 @('gpu-2560x1440-software-decoder','--hevc-software 2560 1440'))

'@
$runner=$runner.Substring(0,$start)+$cases+$runner.Substring($end)
$runner=$runner.Replace('HEVCProbe.exe','HEVCGpuProbe.exe').Replace('WaitForExit(45000)','WaitForExit(60000)').Replace('"$root/*.dll"','"$root/ffmpeg/*.dll"')
$runner=$runner.Replace('$results|Export-Csv', @'
foreach($row in $results){
 $selection=@(Get-Content "$report/$($row.Test)-ffmpeg.txt" | Select-String 'VDENC:' | ForEach-Object {$_.Line.Trim()})
 $row | Add-Member -NotePropertyName ReportedMode -NotePropertyValue ($selection -join '; ')
}
$results|Export-Csv
'@)
[IO.File]::WriteAllText("$out/Run-Diagnostics.ps1",$runner)
Copy-Item "$root/tools/hevc-macbook/README-v3.txt" "$out/README.txt"
Copy-Item "$runtime/sources/*" "$out/sources"
Copy-Item "$work/letsassist_ffmpeg.cpp","$work/letsassist_ffmpeg_decoder.cpp","$work/letsassist_ffmpeg.h","$work/HEVCGpuProbe.lpr","$out/Run-Diagnostics.ps1",$PSCommandPath "$out/sources"
$files=@('HEVCGpuProbe.exe','Run-Diagnostics.cmd','Run-Diagnostics.ps1','README.txt')
$files+=Get-ChildItem "$out/ffmpeg" -File|ForEach-Object {'ffmpeg/'+$_.Name}
$files+=Get-ChildItem "$out/sources" -File|ForEach-Object {'sources/'+$_.Name}
$files|ForEach-Object {[ordered]@{name=$_;sha256=(Get-FileHash "$out/$_").Hash}}|ConvertTo-Json|Set-Content "$out/package-manifest.json"
$files+='package-manifest.json'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$stream=[IO.File]::Open("$out.zip",[IO.FileMode]::Create)
$zip=[IO.Compression.ZipArchive]::new($stream,[IO.Compression.ZipArchiveMode]::Create)
try{foreach($f in $files){$null=[IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip,"$out/$f",$f)}}finally{$zip.Dispose();$stream.Dispose()}
Write-Host "Diagnostic package: $out.zip"
