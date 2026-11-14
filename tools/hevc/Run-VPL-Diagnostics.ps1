param([int]$TimeoutSeconds=240)
$ErrorActionPreference='Stop'
if($TimeoutSeconds -lt 5 -or $TimeoutSeconds -gt 300){throw 'Timeout must be 5..300 seconds'}
$directory=Join-Path $PSScriptRoot ('Reports/'+(Get-Date -Format yyyyMMdd-HHmmss)+'-'+[guid]::NewGuid().ToString('N').Substring(0,8))
New-Item -ItemType Directory -Force $directory | Out-Null
$runs=[Collections.Generic.List[object]]::new()
$report=[ordered]@{version=4;computer=$env:COMPUTERNAME;createdUtc=[datetime]::UtcNow.ToString('o');runs=$runs;scope='Synthetic CPU NV12; system VPL dispatcher; hardware encoding; Media Foundation decoder';targetsKbps=@(2000,4000,1000,4000,1000);phaseFrames=300;nominalFps=30;windowMs=500;requestedBuffersKB=@(250);rateControls=@('vbr');scenes=@('continuous','complex');controls=@('default','qp51','framecap');vbrMaxTargetRatio=1.25}
function Invoke-Child([string]$Executable,[string[]]$Arguments,[string]$Name,[bool]$JsonLines){
    $stdout=Join-Path $directory "$Name.json";$stderr=Join-Path $directory "$Name.stderr.txt"
    $quoted=foreach($arg in $Arguments){if($arg.Contains('"')){throw 'Invalid argument'};'"'+$arg+'"'}
    $p=Start-Process -FilePath (Join-Path $PSScriptRoot $Executable) -ArgumentList ($quoted -join ' ') -WindowStyle Hidden -PassThru -RedirectStandardOutput $stdout -RedirectStandardError $stderr
    $handle=$p.Handle;$timeout=$false
    try{
        if(-not $p.WaitForExit($TimeoutSeconds*1000)){$timeout=$true;$p.Kill();$p.WaitForExit()}
        $result=[ordered]@{executable=$Executable;arguments=$Arguments;timedOut=$timeout;exitCode=$p.ExitCode;outputFile=(Split-Path $stdout -Leaf)}
        try{if($JsonLines){$result.events=@(Get-Content $stdout -Encoding UTF8|Where-Object {$_}|ForEach-Object {$_|ConvertFrom-Json})}else{$result.result=Get-Content $stdout -Raw -Encoding UTF8|ConvertFrom-Json}}catch{$result.parseError=$_.Exception.Message}
        $runs.Add($result);return $result
    }finally{$p.Dispose()}
}
try{
    $report.graphics=@(Get-CimInstance Win32_VideoController|Select-Object Name,DriverVersion)
    $report.os=Get-CimInstance Win32_OperatingSystem|Select-Object Caption,Version,BuildNumber
    $dll=Join-Path $env:WINDIR 'System32/libvpl.dll'
    $report.systemVplPresent=Test-Path -LiteralPath $dll
    if($report.systemVplPresent){$report.systemVplVersion=(Get-Item -LiteralPath $dll).VersionInfo.FileVersion}
    foreach($codec in @('hevc')){
        $decoder=if($codec -eq 'hevc'){'HevcProbe.exe'}else{'H264ControlProbe.exe'}
        $inventory=Invoke-Child $decoder @('inventory') "$codec-inventory" $false
        foreach($width in @(3840)){
          foreach($control in @('default','qp51','framecap')){ foreach($scene in @('continuous','complex')){ $buffer=250; $mode='vbr'
            $height=if($width -eq 1920){1080}else{2160}
            $name="$codec-$width-$mode-$scene-$control-buffer$buffer"
            $fixture=Join-Path $directory "$name.hevcprobe"
            Write-Host "VPL $codec ${width}x$height $mode / $scene / $control / buffer $buffer KB - encode and repeated reset"
            $encoded=Invoke-Child 'VplProbe.exe' @($codec,[string]$width,[string]$height,$fixture,[string]$buffer,$mode,$scene,$control) "$name-encode" $true
            if(-not $encoded.timedOut -and $encoded.exitCode -eq 0){
                $encoded.fixtureSha256=(Get-FileHash -LiteralPath $fixture).Hash
                $encoded.decoderTestSkipped=(@($inventory.result.decoders).Count -eq 0)
                foreach($item in @($inventory.result.decoders)){
                    Write-Host "Decode complete $codec stream ($($item.name))"
                    $null=Invoke-Child $decoder @('decode-stream',[string]$item.index,'0','0',$fixture) "$name-decode-$($item.index)" $false
                }
            }
          } }
        }
    }
}catch{$report.collectionError=$_.Exception.Message;Write-Warning $_}
finally{$report|ConvertTo-Json -Depth 15|Set-Content (Join-Path $directory report.json) -Encoding UTF8;Write-Host "Report: $directory"}
