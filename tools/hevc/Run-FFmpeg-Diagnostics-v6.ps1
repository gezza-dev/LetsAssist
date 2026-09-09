param([ValidateRange(30,600)][int]$TimeoutSeconds=330,
      [ValidateRange(0,15)][int]$AdapterIndex=0,
      [ValidateSet('h264-qsv')][string[]]$Engines=@('h264-qsv'),
      [switch]$Smoke)
$ErrorActionPreference='Stop'
$directory=Join-Path $PSScriptRoot ('Reports/'+(Get-Date -Format yyyyMMdd-HHmmss)+'-'+[guid]::NewGuid().ToString('N').Substring(0,8))
New-Item -ItemType Directory -Force $directory | Out-Null
$runs=[Collections.Generic.List[object]]::new()
$frames=if($Smoke){30}else{300}
$report=[ordered]@{version=6;computer=$env:COMPUTERNAME;createdUtc=[datetime]::UtcNow.ToString('o');runs=$runs;framesPerPhase=$frames;nominalFps=30;adapterIndex=$AdapterIndex;scope='Synthetic unpaced H264 QSV BitrateLimit ON/OFF comparison: 1080p/4K continuous motion, cuts and requested IDR. Fixed 250KB BRC; independent 8MiB output allocation; CPU includes synthetic generation and IO. No network/capture measurement.';dynamicTargetsBps=@(2000000,4000000,1000000,4000000,1000000);initialBufferRatio=0.5;maxTargetRatio=1.25;x264CbrMaxTargetRatio=1.0;expectedEncodeRuns=12}
function Invoke-Probe([string[]]$Arguments,[string]$Name,[string]$RelativeExecutable='FFmpegProbe.exe'){
    $stdout=Join-Path $directory "$Name.jsonl";$stderr=Join-Path $directory "$Name.stderr.txt"
    $quoted=foreach($arg in $Arguments){if($arg.Contains('"')){throw 'Invalid argument'};'"'+$arg+'"'}
    $executable=Join-Path $PSScriptRoot $RelativeExecutable
    $p=Start-Process -FilePath $executable -ArgumentList ($quoted -join ' ') -WorkingDirectory (Split-Path -Parent $executable) -WindowStyle Hidden -PassThru -RedirectStandardOutput $stdout -RedirectStandardError $stderr
    $handle=$p.Handle
    try{
        $timeout=-not $p.WaitForExit($TimeoutSeconds*1000)
        if($timeout){$p.Kill();$p.WaitForExit()}
        $result=[ordered]@{name=$Name;executable=$RelativeExecutable;arguments=$Arguments;timedOut=$timeout;exitCode=$p.ExitCode;outputFile=(Split-Path $stdout -Leaf);stderrFile=(Split-Path $stderr -Leaf);passed=$false}
        try{
            $events=@(Get-Content -LiteralPath $stdout -Encoding UTF8|Where-Object {$_}|ForEach-Object {$_|ConvertFrom-Json})
            $result.events=@($events|Where-Object {$_.event -ne 'packet'})
            $result.packetCount=@($events|Where-Object event -eq 'packet').Count
            $result.passed=(-not $timeout -and $p.ExitCode -eq 0)
            if($Arguments[0] -eq 'encode'){$result.passed=$result.passed -and @($events|Where-Object {$_.event -eq 'encode_summary' -and $_.success}).Count -eq 1}
            if($Arguments[0] -in @('decode','quality','quality-v4')){$result.passed=$result.passed -and @($events|Where-Object {$_.event -eq 'decode_summary' -and $_.success}).Count -eq 1}
            if($Arguments[0] -eq 'encode'){
                $packets=@($events|Where-Object event -eq packet)
                $result.burstWindows=@(foreach($windowFrames in @(3,15)){
                    $sum=[long]0;$peak=[long]0;$peakStart=0
                    for($i=0;$i -lt $packets.Count;$i++){
                        $sum+=$packets[$i].bytes
                        if($i -ge $windowFrames){$sum-=$packets[$i-$windowFrames].bytes}
                        if($i -ge $windowFrames-1 -and $sum -gt $peak){$peak=$sum;$peakStart=$i-$windowFrames+1}
                    }
                    [ordered]@{nominalDurationMs=$windowFrames*1000/30;maxBytes=$peak;startFrame=$peakStart;nominalBps=$peak*8*30/$windowFrames}
                })
                $result.keyframeChecks=@($events|Where-Object event -eq keyframe_request|ForEach-Object {
                    $request=$_;$packet=$packets|Where-Object pts -eq $request.frame|Select-Object -First 1
                    [ordered]@{frame=$request.frame;immediateIdr=($null -ne $packet -and $packet.idrNals -gt 0 -and $packet.key -eq 1);bytes=$packet.bytes;submitToPacketUs=$packet.submitToPacketUs}
                })
                $result.keyframeRequestsApplied=@($result.keyframeChecks|Where-Object {-not $_.immediateIdr}).Count -eq 0
                $result.passed=$result.passed -and $result.keyframeRequestsApplied
                $log=Get-Content -LiteralPath $stderr -Raw
                $result.initialBackend=[ordered]@{}
                foreach($key in @('VDENC','GPB','GopRefDist','TargetUsage','RateControlMethod','BufferSizeInKB')){
                    $match=[regex]::Match($log,([regex]::Escape($key)+':\s*([A-Za-z0-9_]+)'))
                    if($match.Success){$result.initialBackend[$key]=$match.Groups[1].Value}
                }
                $result.x264Applied=@([regex]::Matches($log,'LetsAssist x264 applied: frame=(\d+) TargetKbps=(\d+) BufferKbits=(\d+) MaxKbps=(\d+) BFrames=(\d+) Lookahead=(\d+)')|ForEach-Object {
                    [ordered]@{frame=[int]$_.Groups[1].Value;targetKbps=[int]$_.Groups[2].Value;bufferKbits=[int]$_.Groups[3].Value;maxKbps=[int]$_.Groups[4].Value;bFrames=[int]$_.Groups[5].Value;lookahead=[int]$_.Groups[6].Value}
                })
                $result.x264Reconfigs=@([regex]::Matches($log,'LetsAssist x264 reconfig: status=(-?\d+) RequestedKbps=(\d+) ActualKbps=(\d+) BufferKbits=(\d+) MaxKbps=(\d+)')|ForEach-Object {
                    [ordered]@{status=[int]$_.Groups[1].Value;requestedKbps=[int]$_.Groups[2].Value;actualKbps=[int]$_.Groups[3].Value;bufferKbits=[int]$_.Groups[4].Value;maxKbps=[int]$_.Groups[5].Value}
                })
                $result.bitrateLimitTraces=@([regex]::Matches($log,'LetsAssist AVC limit: stage=(\w+) readback=(\d+) status=(-?\d+) requested=(-?\d+) present=(\d+) BitrateLimit=(\d+) TargetKbps=(\d+) MaxKbps=(\d+) BufferKB=(\d+) Multiplier=(\d+)')|ForEach-Object {
                    [ordered]@{stage=$_.Groups[1].Value;readback=[int]$_.Groups[2].Value;status=[int]$_.Groups[3].Value;requested=[int]$_.Groups[4].Value;present=[int]$_.Groups[5].Value;bitrateLimit=[int]$_.Groups[6].Value;targetKbps=[int]$_.Groups[7].Value;maxKbps=[int]$_.Groups[8].Value;bufferKB=[int]$_.Groups[9].Value;multiplier=[int]$_.Groups[10].Value}
                })
                $result.parameterResetLogCount=[regex]::Matches($log,'Parameter change, call msdk reset').Count
                $result.gpbOffRequestApplied=if($result.initialBackend.Contains('GPB')){$result.initialBackend.GPB -eq 'OFF'}else{$null}
                $profile=$events|Where-Object event -eq 'profile_request'|Select-Object -First 1
                $result.lowPowerRequestApplied=if($profile.lowPower -ne 'auto' -and $result.initialBackend.Contains('VDENC')){
                    ($profile.lowPower -eq '1') -eq ($result.initialBackend.VDENC -eq 'ON')
                }else{$null}
                $result.runtimeReadbacks=@([regex]::Matches($log,'LetsAssist reset readback: status=(-?\d+) BufferKB=(\d+) TargetKbps=(\d+) MaxKbps=(\d+) Multiplier=(\d+)')|ForEach-Object {
                    [ordered]@{status=[int]$_.Groups[1].Value;bufferKB=[int]$_.Groups[2].Value;targetKbps=[int]$_.Groups[3].Value;maxKbps=[int]$_.Groups[4].Value;multiplier=[int]$_.Groups[5].Value}
                })
                $result.controlReadbacks=@([regex]::Matches($log,'LetsAssist controls readback: stage=(initial|reset) status=(-?\d+) MaxFrameSize=(\d+) MaxFrameSizeI=(\d+) MaxFrameSizeP=(\d+) LowDelayBRC=(\d+) BufferKB=(\d+) TargetKbps=(\d+) MaxKbps=(\d+) Multiplier=(\d+)')|ForEach-Object {
                    [ordered]@{stage=$_.Groups[1].Value;status=[int]$_.Groups[2].Value;maxFrameSize=[long]$_.Groups[3].Value;maxFrameSizeI=[long]$_.Groups[4].Value;maxFrameSizeP=[long]$_.Groups[5].Value;lowDelayBrc=[int]$_.Groups[6].Value;bufferKB=[int]$_.Groups[7].Value;targetKbps=[int]$_.Groups[8].Value;maxKbps=[int]$_.Groups[9].Value;multiplier=[int]$_.Groups[10].Value}
                })
                $result.controlNegotiation=@([regex]::Matches($log,'LetsAssist controls negotiation: stage=(submitted|query|init|reset_input) status=(-?\d+) CO2=(\d+) CO3=(\d+) MaxFrameSize=(\d+) MaxFrameSizeI=(\d+) MaxFrameSizeP=(\d+) LowDelayBRC=(\d+)')|ForEach-Object {
                    [ordered]@{stage=$_.Groups[1].Value;status=[int]$_.Groups[2].Value;co2=[int]$_.Groups[3].Value;co3=[int]$_.Groups[4].Value;maxFrameSize=[long]$_.Groups[5].Value;maxFrameSizeI=[long]$_.Groups[6].Value;maxFrameSizeP=[long]$_.Groups[7].Value;lowDelayBrc=[int]$_.Groups[8].Value}
                })
                $request=$events|Where-Object event -eq burst_request|Select-Object -First 1
                $result.burstControlRequest=$request
                $result.controlChecks=@(foreach($phase in 0..4){
                    $all=@($packets|Where-Object {[math]::Floor($_.pts/[int]$Arguments[5]) -eq $phase})
                    $idr=@($all|Where-Object {$_.idrNals -gt 0})
                    $observed=if($result.controlReadbacks.Count -gt $phase){$result.controlReadbacks[$phase]}else{$null}
                    $known=$null -ne $observed -and $observed.status -ge 0
                    $configured=if($known){($request.maxFrameSize -eq 0 -or $observed.maxFrameSize -eq $request.maxFrameSize) -and ($request.maxFrameSizeI -eq 0 -or $observed.maxFrameSizeI -eq $request.maxFrameSizeI) -and ($request.lowDelayBrc -eq 0 -or $observed.lowDelayBrc -eq $request.lowDelayBrc)}else{$null}
                    $requestedOver=if($request.maxFrameSize -gt 0){@($all|Where-Object {$_.bytes -gt $request.maxFrameSize}).Count}elseif($request.maxFrameSizeI -gt 0){@($idr|Where-Object {$_.bytes -gt $request.maxFrameSizeI}).Count}else{$null}
                    $hasLimit=$known -and ($observed.maxFrameSize -gt 0 -or $observed.maxFrameSizeI -gt 0 -or $observed.maxFrameSizeP -gt 0)
                    $acceptedOver=if($hasLimit){@($all|Where-Object {
                        ($observed.maxFrameSize -gt 0 -and $_.bytes -gt $observed.maxFrameSize) -or
                        ($_.idrNals -gt 0 -and $observed.maxFrameSizeI -gt 0 -and $_.bytes -gt $observed.maxFrameSizeI) -or
                        ($_.idrNals -eq 0 -and $observed.maxFrameSizeP -gt 0 -and $_.bytes -gt $observed.maxFrameSizeP)
                    }).Count}else{$null}
                    [ordered]@{phase=$phase;readbackKnown=$known;configuredAsRequested=$configured;acceptedLimitAvailable=$hasLimit;maxFrameBytes=($all|Measure-Object bytes -Maximum).Maximum;maxIdrBytes=($idr|Measure-Object bytes -Maximum).Maximum;requestedLimitExceededPackets=$requestedOver;acceptedLimitExceededPackets=$acceptedOver}
                })
            }
        }catch{$result.parseError=$_.Exception.Message;$result.passed=$false}
        $runs.Add($result)
        return $result
    }finally{if(-not $p.HasExited){$p.Kill();$p.WaitForExit()};$p.Dispose()}
}
try{
    $report.graphics=@(Get-CimInstance Win32_VideoController|Select-Object Name,DriverVersion,PNPDeviceID)
    $report.os=Get-CimInstance Win32_OperatingSystem|Select-Object Caption,Version,BuildNumber
    $packageFiles=@(Get-ChildItem -LiteralPath $PSScriptRoot -File)+@(Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot experiment) -File)
    $report.packageHashes=@($packageFiles|Where-Object {$_.Extension -in @('.exe','.dll')}|ForEach-Object {[ordered]@{name=$_.FullName.Substring($PSScriptRoot.Length+1);sha256=(Get-FileHash -LiteralPath $_.FullName).Hash}})
    $report.cpu=Get-CimInstance Win32_Processor|Select-Object Name,NumberOfCores,NumberOfLogicalProcessors
    $null=Invoke-Probe @('inventory') 'inventory'
    $null=Invoke-Probe @('inventory') 'experiment-inventory' 'experiment/FFmpegProbe.exe'
    $cases=@()
    foreach($engine in @($Engines|Select-Object -Unique)){
        foreach($width in @(1920,3840)){
            foreach($scenario in @('continuous','complex','recovery')){
                $scene=if($scenario -eq 'complex'){'complex'}else{'continuous'}
                $keys=if($scenario -eq 'recovery'){'request'}else{'none'}
                $lowPower=if($engine -like 'x264*'){'auto'}else{'1'}
                $allocation=if($engine -like 'x264*'){0}else{8388608}
                foreach($limit in @(1,0)){$cases+=,@($engine,$width,$scene,'dynamic',250,250,$lowPower,'veryfast','experiment',$allocation,$keys,'baseline',$scenario,$limit)}
            }
        }
    }
    $report.expectedEncodeRuns=$cases.Count
    $report.engines=@($Engines|Select-Object -Unique)
    foreach($case in $cases){
        $name="$($case[0])-$($case[1])-limit$($case[13])-$($case[12])";$fixture=Join-Path $directory "$name.ffdiag"
        $exe=if($case[8] -eq 'experiment'){'experiment/FFmpegProbe.exe'}else{'FFmpegProbe.exe'}
        Write-Host "Testing $name ($($frames*5) frames) ..."
        $encoded=Invoke-Probe @('encode',[string]$case[0],[string]$case[1],[string]$case[2],$fixture,[string]$frames,[string]$AdapterIndex,[string]$case[3],[string]$case[4],[string]$case[5],[string]$case[6],[string]$case[7],[string]$case[9],[string]$case[10],[string]$case[11],[string]$case[13]) "$name-encode" $exe
        if(Test-Path -LiteralPath $fixture){$encoded.fixtureSha256=(Get-FileHash -LiteralPath $fixture).Hash;$encoded.fixtureBytes=(Get-Item -LiteralPath $fixture).Length}
        if($encoded.passed){
            Write-Host "  Encoding completed; checking full decode and requested recovery."
            $decoded=Invoke-Probe @('quality-v4',$fixture,[string]$case[2],[string]$frames) "$name-decode"
            if($case[10] -eq 'request'){
                foreach($start in @([int]($frames/2),[int]($frames*2+$frames/2))){
                    $null=Invoke-Probe @('quality-v4',$fixture,[string]$case[2],[string]$frames,[string]$start) "$name-recovery-$start"
                }
            }
            $summary=$decoded.events|Where-Object event -eq 'decode_summary'
            Write-Host "  Encode passed; decode passed: $($decoded.passed); B frames: $($summary.bFrames); output order violations: $($summary.frameOrderViolations)"
        }else{Write-Host '  Encode failed or timed out; diagnostic evidence retained. Continuing.'}
        $report|ConvertTo-Json -Depth 15|Set-Content -LiteralPath (Join-Path $directory report.json) -Encoding UTF8
    }
}catch{$report.collectionError=$_.Exception.Message;Write-Warning $_}
finally{
    $report.failedRuns=@($runs|Where-Object {-not $_.passed}).Count
    $report|ConvertTo-Json -Depth 15|Set-Content -LiteralPath (Join-Path $directory report.json) -Encoding UTF8
    Write-Host "Report: $directory"
    Write-Host "Failed diagnostic runs: $($report.failedRuns). A failure is a result; send the entire Reports folder."
}
