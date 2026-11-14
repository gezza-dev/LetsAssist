param([Parameter(Mandatory=$true)][string]$ReportDirectory)
$ErrorActionPreference='Stop'
$report=Get-Content -LiteralPath (Join-Path $ReportDirectory 'report.json') -Raw -Encoding UTF8|ConvertFrom-Json
if($report.collectionError){throw $report.collectionError}
function Require([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
$expected=$report.framesPerPhase*5
$validated=[Collections.Generic.List[object]]::new()
foreach($run in @($report.runs|Where-Object {$_.name -like '*-encode'})){
    $events=@(Get-Content -LiteralPath (Join-Path $ReportDirectory $run.outputFile) -Encoding UTF8|ForEach-Object {$_|ConvertFrom-Json})
    $packets=@($events|Where-Object event -eq packet)
    $path=Join-Path $ReportDirectory (Split-Path $run.arguments[4] -Leaf)
    if($run.fixtureSha256){Require ((Get-FileHash -LiteralPath $path).Hash -eq $run.fixtureSha256) "$($run.name): hash"}
    if(-not $run.passed){
        Require ($run.timedOut -or $run.exitCode -ne 0 -or @($events|Where-Object event -eq error).Count -gt 0 -or ($report.version -ge 3 -and -not $run.keyframeRequestsApplied)) 'Unexplained failure'
        $validated.Add([ordered]@{name=$run.name;encodePassed=$false;packets=$packets.Count})
        continue
    }
    Require ($packets.Count -eq $expected) "$($run.name): packet count"
    $reader=[IO.BinaryReader]::new([IO.File]::OpenRead($path))
    try{
        Require ($reader.ReadUInt64() -eq [uint64]0x314741494446414c) 'Signature'
        $width=$reader.ReadUInt32();$height=$reader.ReadUInt32();$codec=$reader.ReadUInt32();$count=$reader.ReadUInt32()
        Require ($width -eq [int]$run.arguments[2] -and $height -eq $width*9/16 -and $count -eq $expected) 'Header'
        Require ($codec -eq $(if($run.arguments[1] -eq 'vp9'){2}elseif($run.arguments[1] -in @('h264-qsv','x264','x264-cbr')){3}else{1})) 'Codec'
        $seen=@{};$total=[long]0;$zeroTotal=[long]0
        foreach($packet in $packets){
            $pts=$reader.ReadInt64();$size=$reader.ReadUInt32()
            Require ($pts -eq $packet.pts -and $pts -ge 0 -and $pts -lt $expected -and -not $seen.ContainsKey($pts)) 'PTS'
            Require ($size -eq $packet.bytes -and $size -gt 0 -and $size -le 16777216) 'Packet size'
            $seen[$pts]=$true;$bytes=$reader.ReadBytes($size);Require ($bytes.Length -eq $size) 'Truncated packet'
            $zeros=0;while($zeros -lt $size -and $bytes[$size-1-$zeros] -eq 0){$zeros++}
            Require ($zeros -eq $packet.trailingZeros) 'Trailing zeros'
            $total+=$size;$zeroTotal+=$zeros
        }
        Require ($reader.BaseStream.Position -eq $reader.BaseStream.Length) 'Extra data'
    }finally{$reader.Dispose()}
    $summary=@($events|Where-Object event -eq encode_summary)
    Require ($summary.Count -eq 1 -and $summary[0].bytes -eq $total -and $summary[0].success) 'Summary'
    if($report.version -ge 5){
        Require ($summary[0].cpuTimeUs -gt 0 -and $summary[0].peakWorkingSetBytes -gt 0) 'CPU/memory metrics missing'
        if($run.arguments[1] -eq 'h264-qsv'){
            if($report.version -ge 6){
                $traces=@($run.bitrateLimitTraces)
                $readbacks=@($traces|Where-Object readback -eq 1)
                Require ($traces.Count -eq 12 -and $readbacks.Count -eq 5) 'AVC limit trace coverage'
                Require ($readbacks[0].stage -eq 'initial' -and @($readbacks|Where-Object stage -eq reset).Count -eq 4) 'AVC limit readback stages'
                Require (@($traces|Where-Object {$_.requested -ne [int]$run.arguments[15] -or $_.present -ne 1 -or $_.status -lt 0}).Count -eq 0) 'AVC limit request/native status'
                $nativeLog=Get-Content -LiteralPath (Join-Path $ReportDirectory $run.stderrFile) -Raw
                Require ([regex]::Matches($nativeLog,'LetsAssist AVC limit:').Count -eq $traces.Count) 'AVC native trace count'
                foreach($trace in $traces){
                    $expectedLine='stage={0} readback={1} status={2} requested={3} present={4} BitrateLimit={5} TargetKbps={6} MaxKbps={7} BufferKB={8} Multiplier={9}' -f $trace.stage,$trace.readback,$trace.status,$trace.requested,$trace.present,$trace.bitrateLimit,$trace.targetKbps,$trace.maxKbps,$trace.bufferKB,$trace.multiplier
                    Require ($nativeLog.Contains($expectedLine)) 'AVC native trace values'
                }
                foreach($rb in $readbacks){Require ($rb.targetKbps -gt 0 -and $rb.maxKbps -gt 0 -and $rb.bufferKB -eq 250) 'AVC readback rate/buffer'}
                # ON/OFF acceptance and target compliance are experimental outcomes,
                # deliberately not requirements for a functionally valid fixture.
            }
            Require ($run.runtimeReadbacks.Count -eq 4 -and $run.parameterResetLogCount -eq 4) 'H264 QSV reset traces'
            foreach($rb in $run.runtimeReadbacks){Require ($rb.status -ge 0 -and $rb.bufferKB -gt 0 -and $rb.targetKbps -gt 0) 'H264 QSV accepted parameters'}
        }
        if($run.arguments[1] -like 'x264*'){
            $changes=@($run.x264Reconfigs)
            Require ($changes.Count -eq 8) 'x264 reconfiguration count'
            Require (@($changes|Where-Object status -ne 0).Count -eq 0) 'x264 reconfig return'
            $applied=@($run.x264Applied);Require ($applied.Count -eq 5) 'x264 applied count'
            $targets=@(2000,4000,1000,4000,1000)
            $ratio=if($run.arguments[1] -eq 'x264-cbr'){1.0}else{1.25}
            for($j=0;$j -lt 5;$j++){
                $actual=$applied[$j]
                Require ($actual.frame -eq $j*$report.framesPerPhase -and $actual.targetKbps -eq $targets[$j] -and $actual.bufferKbits -eq 2000 -and $actual.maxKbps -eq $targets[$j]*$ratio -and $actual.bFrames -eq 0 -and $actual.lookahead -eq 0) 'x264 applied parameters'
            }
        }
    }
    if($report.version -ge 4 -and $run.arguments[1] -in @('qsv-cpu','qsv-upload')){
        Require ($run.controlReadbacks.Count -eq 5 -and $run.controlChecks.Count -eq 5) 'Control snapshot count'
        $req=@($events|Where-Object event -eq burst_request)
        Require ($req.Count -eq 1) 'Control request count'
        $neg=@($run.controlNegotiation)
        Require ($neg.Count -eq 7 -and $neg[0].stage -eq 'submitted' -and $neg[1].stage -eq 'query' -and $neg[2].stage -eq 'init') 'Native negotiation trace'
        Require ($neg[0].co2 -eq 1 -and $neg[0].co3 -eq 1 -and $neg[0].maxFrameSize -eq $req[0].maxFrameSize -and $neg[0].maxFrameSizeI -eq $req[0].maxFrameSizeI -and ($req[0].lowDelayBrc -eq 0 -or $neg[0].lowDelayBrc -eq $req[0].lowDelayBrc)) 'Native submitted controls'
        foreach($n in $neg[3..6]){Require ($n.stage -eq 'reset_input') 'Reset input trace'}
        foreach($phase in 0..4){
            $snap=$run.controlReadbacks[$phase];$ck=$run.controlChecks[$phase]
            Require ($snap.stage -eq $(if($phase -eq 0){'initial'}else{'reset'}) -and $ck.phase -eq $phase) 'Control snapshot stage'
            $subset=@($packets|Where-Object {[math]::Floor($_.pts/$report.framesPerPhase) -eq $phase})
            $idrs=@($subset|Where-Object {$_.idrNals -gt 0})
            Require ($ck.maxFrameBytes -eq ($subset|Measure-Object bytes -Maximum).Maximum -and $ck.maxIdrBytes -eq ($idrs|Measure-Object bytes -Maximum).Maximum) 'Control packet maxima'
            $over=if($req[0].maxFrameSize -gt 0){@($subset|Where-Object {$_.bytes -gt $req[0].maxFrameSize}).Count}elseif($req[0].maxFrameSizeI -gt 0){@($idrs|Where-Object {$_.bytes -gt $req[0].maxFrameSizeI}).Count}else{$null}
            Require ($ck.requestedLimitExceededPackets -eq $over -and $ck.readbackKnown -eq ($snap.status -ge 0)) 'Requested cap accounting'
            if($snap.status -ge 0){
                $configured=($req[0].maxFrameSize -eq 0 -or $snap.maxFrameSize -eq $req[0].maxFrameSize) -and ($req[0].maxFrameSizeI -eq 0 -or $snap.maxFrameSizeI -eq $req[0].maxFrameSizeI) -and ($req[0].lowDelayBrc -eq 0 -or $snap.lowDelayBrc -eq $req[0].lowDelayBrc)
                $has=$snap.maxFrameSize -gt 0 -or $snap.maxFrameSizeI -gt 0 -or $snap.maxFrameSizeP -gt 0
                $over=if($has){@($subset|Where-Object {($snap.maxFrameSize -gt 0 -and $_.bytes -gt $snap.maxFrameSize) -or ($_.idrNals -gt 0 -and $snap.maxFrameSizeI -gt 0 -and $_.bytes -gt $snap.maxFrameSizeI) -or ($_.idrNals -eq 0 -and $snap.maxFrameSizeP -gt 0 -and $_.bytes -gt $snap.maxFrameSizeP)}).Count}else{$null}
                Require ($ck.configuredAsRequested -eq $configured -and $ck.acceptedLimitAvailable -eq $has -and $ck.acceptedLimitExceededPackets -eq $over) 'Accepted cap accounting'
            }
        }
    }
    $phases=@($events|Where-Object event -eq phase);Require ($phases.Count -eq 5) 'Phases'
    foreach($phase in $phases){
        $subset=@($packets|Where-Object {[math]::Floor($_.pts/$report.framesPerPhase) -eq $phase.phase})
        $settled=@($subset|Where-Object {($_.pts%$report.framesPerPhase) -ge $report.framesPerPhase/2})
        Require ($subset.Count -eq $report.framesPerPhase -and ($subset|Measure-Object bytes -Sum).Sum -eq $phase.bytes) 'Phase accounting'
        $bps=[math]::Floor(($settled|Measure-Object bytes -Sum).Sum*8*30/($report.framesPerPhase/2))
        Require ($bps -eq $phase.settledBps) 'Settled bitrate'
    }
    $windows=@($events|Where-Object event -eq window);Require ($windows.Count -eq $expected/15) 'Window count'
    foreach($window in $windows){
        $subset=@($packets|Where-Object {[math]::Floor($_.pts/15)*500 -eq $window.startMs})
        Require (($subset|Measure-Object bytes -Sum).Sum*16 -eq $window.bps) 'Window bitrate'
        Require (($subset|Measure-Object trailingZeros -Sum).Sum*16 -eq $window.trailingZeroBps) 'Window zeros'
    }
    $decoded=@($report.runs|Where-Object {$_.name -eq ($run.name -replace '-encode$','-decode')})
    Require ($decoded.Count -eq 1 -and $decoded[0].passed) 'Decode failed or missing'
    $decodeSummary=@($decoded[0].events|Where-Object event -eq decode_summary)
    Require ($decodeSummary.Count -eq 1 -and $decodeSummary[0].frames -eq $expected) 'Decode frames'
    if($report.version -ge 2){
        Require ($decodeSummary[0].packetOrderViolations -eq 0 -and $decodeSummary[0].frameOrderViolations -eq 0) 'Observed decode order'
        Require ($decodeSummary[0].zeroBRequirementMet -eq ($decodeSummary[0].bFrames -eq 0)) 'B-frame accounting'
    }else{Require ($decodeSummary[0].bFrames -eq 0) 'V1 strict B-frame requirement'}
    if($report.version -ge 3){
        $samples=@($decoded[0].events|Where-Object event -eq quality_sample)
        $samplePts=@(0..($expected-1)|Where-Object {$_%30 -eq 0 -or $_%$report.framesPerPhase -eq $report.framesPerPhase/2})
        if($report.version -ge 4){
            $extra=foreach($at in @(0,[int]($report.framesPerPhase/2),[int]($report.framesPerPhase*2+$report.framesPerPhase/2))){foreach($offset in @(0,1,2,3,5,10,15,30)){if($at+$offset -lt $expected){$at+$offset}}}
            $samplePts=@(($samplePts+$extra)|Sort-Object -Unique)
        }
        Require ($samples.Count -eq $samplePts.Count) 'Quality sample count'
        for($i=0;$i -lt $samples.Count;$i++){
            $sample=$samples[$i];Require ($sample.pts -eq $samplePts[$i] -and $sample.pixels -eq $width*$height -and $sample.lumaSse -ge 0 -and $sample.edgePixels -gt 0 -and $sample.edgeAbsoluteError -ge 0) 'Quality sample accounting'
            Require ($sample.phase -eq [math]::Floor($sample.pts/$report.framesPerPhase) -and $sample.lumaSse -le 65025.0*$sample.pixels -and $sample.edgePixels -le $sample.pixels -and $sample.edgeAbsoluteError -le 255.0*$sample.edgePixels -and $sample.losslessLuma -eq ($sample.lumaSse -eq 0)) 'Quality metric bounds'
            if($sample.lumaSse -gt 0){$psnr=10*[math]::Log10(65025.0*$sample.pixels/$sample.lumaSse);Require ([math]::Abs($psnr-$sample.lumaPsnrDb) -lt 0.001) 'PSNR calculation'}
        }
        foreach($phase in 0..4){
            $mid=[int]($phase*$report.framesPerPhase+$report.framesPerPhase/2)
            foreach($kind in @('reference','decoded')){
                $crop=[IO.File]::ReadAllBytes("$path.frame$mid.$kind.pgm")
                Require ($crop.Length -eq 131087 -and [Text.Encoding]::ASCII.GetString($crop,0,15) -eq "P5`n512 256`n255`n") 'Quality crop geometry'
            }
        }
        $requests=@($events|Where-Object event -eq keyframe_request)
        $wanted=if($run.arguments[13] -eq 'request'){2}else{0}
        Require ($requests.Count -eq $wanted) 'Keyframe request count'
        foreach($request in $requests){
            $packet=@($packets|Where-Object pts -eq $request.frame)
            Require ($packet.Count -eq 1 -and $packet[0].idrNals -gt 0 -and $packet[0].key -eq 1) 'Immediate requested IDR'
            $recovery=@($report.runs|Where-Object name -eq ($run.name -replace '-encode$',"-recovery-$($request.frame)"))
            Require ($recovery.Count -eq 1 -and $recovery[0].passed) 'Fresh decoder recovery'
            $rs=@($recovery[0].events|Where-Object event -eq decode_summary)
            Require ($rs.Count -eq 1 -and $rs[0].frames -eq $expected-$request.frame -and $rs[0].startFrame -eq $request.frame -and $rs[0].packetOrderViolations -eq 0 -and $rs[0].frameOrderViolations -eq 0) 'Recovery frame accounting'
            $rq=@($recovery[0].events|Where-Object event -eq quality_sample)
            $fq=@($samples|Where-Object {$_.pts -ge $request.frame})
            Require ($rq.Count -eq $fq.Count) 'Recovery quality sample count'
            for($j=0;$j -lt $rq.Count;$j++){Require ($rq[$j].pts -eq $fq[$j].pts -and $rq[$j].lumaSse -eq $fq[$j].lumaSse -and $rq[$j].edgeAbsoluteError -eq $fq[$j].edgeAbsoluteError) 'Recovery quality differs'}
        }
        Require ((@($packets|Where-Object {$_.irapNals -gt 0}).Count) -eq 1+$wanted) 'Unexpected random access frame'
    }
    $validated.Add([ordered]@{name=$run.name;encodePassed=$true;packets=$expected;bytes=$total;trailingZeros=$zeroTotal;windows=$windows.Count;decodePassed=$true;settledBps=@($phases|ForEach-Object settledBps);irapNals=@($phases|ForEach-Object irapNals)})
}
Require ($validated.Count -eq $(if($report.version -ge 2){$report.expectedEncodeRuns}else{12})) 'Incomplete suite'
if($report.version -eq 6){
    Require ($report.expectedEncodeRuns -eq 12) 'AVC limit matrix size'
    foreach($width in @(1920,3840)){
        foreach($scenario in @('continuous','complex','recovery')){
            $pair=@()
            foreach($limit in @(1,0)){
                $name="h264-qsv-$width-limit$limit-$scenario-encode"
                $match=@($report.runs|Where-Object name -eq $name)
                Require ($match.Count -eq 1 -and $match[0].arguments[15] -eq [string]$limit) 'AVC limit matrix coverage'
                $pair+=$match[0]
            }
            foreach($index in @(0,1,2,3,5,6,7,8,9,10,11,12,13,14)){
                Require ($pair[0].arguments[$index] -ceq $pair[1].arguments[$index]) 'AVC limit paired settings differ'
            }
        }
    }
}
$validated|ConvertTo-Json -Depth 6
