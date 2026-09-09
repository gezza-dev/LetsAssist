param([ValidateRange(30,600)][int]$TimeoutSeconds=330,
      [ValidateRange(0,15)][int]$AdapterIndex=0,
      [switch]$Smoke)
$ErrorActionPreference='Stop'
$directory=Join-Path $PSScriptRoot ('Reports/'+(Get-Date -Format yyyyMMdd-HHmmss)+'-'+[guid]::NewGuid().ToString('N').Substring(0,8))
New-Item -ItemType Directory -Force $directory | Out-Null
$runs=[Collections.Generic.List[object]]::new()
$frames=if($Smoke){30}else{300}
$report=[ordered]@{version=1;computer=$env:COMPUTERNAME;createdUtc=[datetime]::UtcNow.ToString('o');runs=$runs;framesPerPhase=$frames;nominalFps=30;adapterIndex=$AdapterIndex;scope='Synthetic input; unpaced encoding; QSV CPU/D3D11 upload and software VP9. Software decoding. No capture, network, pixel quality or zero-copy claim.';dynamicTargetsBps=@(2000000,4000000,1000000,4000000,1000000);fixedTargetBps=2000000;buffersKB=@(250,1000);initialBufferRatio=0.5;maxTargetRatio=1.25}
function Invoke-Probe([string[]]$Arguments,[string]$Name){
    $stdout=Join-Path $directory "$Name.jsonl";$stderr=Join-Path $directory "$Name.stderr.txt"
    $quoted=foreach($arg in $Arguments){if($arg.Contains('"')){throw 'Invalid argument'};'"'+$arg+'"'}
    $p=Start-Process -FilePath (Join-Path $PSScriptRoot 'FFmpegProbe.exe') -ArgumentList ($quoted -join ' ') -WorkingDirectory $PSScriptRoot -WindowStyle Hidden -PassThru -RedirectStandardOutput $stdout -RedirectStandardError $stderr
    $handle=$p.Handle
    try{
        $timeout=-not $p.WaitForExit($TimeoutSeconds*1000)
        if($timeout){$p.Kill();$p.WaitForExit()}
        $result=[ordered]@{name=$Name;arguments=$Arguments;timedOut=$timeout;exitCode=$p.ExitCode;outputFile=(Split-Path $stdout -Leaf);stderrFile=(Split-Path $stderr -Leaf);passed=$false}
        try{
            $events=@(Get-Content -LiteralPath $stdout -Encoding UTF8|Where-Object {$_}|ForEach-Object {$_|ConvertFrom-Json})
            $result.events=@($events|Where-Object {$_.event -ne 'packet'})
            $result.packetCount=@($events|Where-Object event -eq 'packet').Count
            $result.passed=(-not $timeout -and $p.ExitCode -eq 0)
            if($Arguments[0] -eq 'encode'){$result.passed=$result.passed -and @($events|Where-Object {$_.event -eq 'encode_summary' -and $_.success}).Count -eq 1}
            if($Arguments[0] -eq 'decode'){$result.passed=$result.passed -and @($events|Where-Object {$_.event -eq 'decode_summary' -and $_.success}).Count -eq 1}
        }catch{$result.parseError=$_.Exception.Message}
        $runs.Add($result)
        return $result
    }finally{if(-not $p.HasExited){$p.Kill();$p.WaitForExit()};$p.Dispose()}
}
try{
    $report.graphics=@(Get-CimInstance Win32_VideoController|Select-Object Name,DriverVersion,PNPDeviceID)
    $report.os=Get-CimInstance Win32_OperatingSystem|Select-Object Caption,Version,BuildNumber
    $report.packageHashes=@(Get-ChildItem -LiteralPath $PSScriptRoot -File|Where-Object {$_.Extension -in @('.exe','.dll')}|ForEach-Object {[ordered]@{name=$_.Name;sha256=(Get-FileHash -LiteralPath $_.FullName).Hash}})
    $null=Invoke-Probe @('inventory') 'inventory'
    $cases=@(
        @('qsv-cpu',1920,'continuous','dynamic',250),
        @('qsv-cpu',3840,'continuous','dynamic',250),
        @('qsv-cpu',3840,'complex','dynamic',250),
        @('qsv-upload',3840,'continuous','dynamic',250),
        @('qsv-upload',3840,'complex','dynamic',250),
        @('qsv-cpu',3840,'continuous','fixed',250),
        @('qsv-upload',3840,'continuous','fixed',250),
        @('qsv-cpu',3840,'continuous','dynamic',1000),
        @('qsv-cpu',3840,'complex','dynamic',1000),
        @('qsv-upload',3840,'continuous','dynamic',1000),
        @('vp9',1920,'continuous','dynamic',250),
        @('vp9',3840,'continuous','dynamic',250))
    foreach($case in $cases){
        $name=$case -join '-';$fixture=Join-Path $directory "$name.ffdiag"
        Write-Host "Testing $name ($($frames*5) frames) ..."
        $encoded=Invoke-Probe @('encode',[string]$case[0],[string]$case[1],[string]$case[2],$fixture,[string]$frames,[string]$AdapterIndex,[string]$case[3],[string]$case[4]) "$name-encode"
        if(Test-Path -LiteralPath $fixture){$encoded.fixtureSha256=(Get-FileHash -LiteralPath $fixture).Hash;$encoded.fixtureBytes=(Get-Item -LiteralPath $fixture).Length}
        if($encoded.passed){
            $decoded=Invoke-Probe @('decode',$fixture) "$name-decode"
            Write-Host "  Encode passed; decode passed: $($decoded.passed)"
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
