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
        Require ($codec -eq $(if($run.arguments[1] -eq 'vp9'){2}else{1})) 'Codec'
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
        Require (($packets|Measure-Object irapNals -Sum).Sum -eq 1+$wanted) 'Unexpected random access frame'
    }
    $validated.Add([ordered]@{name=$run.name;encodePassed=$true;packets=$expected;bytes=$total;trailingZeros=$zeroTotal;windows=$windows.Count;decodePassed=$true;settledBps=@($phases|ForEach-Object settledBps);irapNals=@($phases|ForEach-Object irapNals)})
}
Require ($validated.Count -eq $(if($report.version -ge 2){$report.expectedEncodeRuns}else{12})) 'Incomplete suite'
$validated|ConvertTo-Json -Depth 6
