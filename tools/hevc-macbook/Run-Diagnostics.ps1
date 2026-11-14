$ErrorActionPreference='Stop'
$root=$PSScriptRoot
$report=Join-Path $root ('Reports/'+(Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Force $report|Out-Null
Get-CimInstance Win32_OperatingSystem | Select-Object Caption,Version,BuildNumber,OSArchitecture | Format-List | Out-File "$report/system.txt"
Get-CimInstance Win32_Processor | Select-Object Name,NumberOfCores,NumberOfLogicalProcessors | Format-List | Out-File "$report/system.txt" -Append
Get-CimInstance Win32_VideoController | Select-Object Name,DriverVersion,DriverDate,PNPDeviceID | Format-List | Out-File "$report/system.txt" -Append
Get-ChildItem "$root/*.dll" | Get-FileHash | Format-Table -AutoSize | Out-File "$report/libraries.txt"
$cases=@(
 @('h264-control','h264 1 640 360 0'),
 @('hevc-lowpower-on','hevc 1 640 360 0'),
 @('hevc-lowpower-off','hevc 0 640 360 0'),
 @('hevc-lowpower-auto','hevc -1 640 360 0'),
 @('hevc-minimal-off','hevc 0 640 360 1'),
 @('hevc-minimal-auto','hevc -1 640 360 1'),
 @('hevc-native-on','hevc 1 2304 1440 0'),
 @('hevc-native-off','hevc 0 2304 1440 0'))
$results=@()
foreach($case in $cases){
 Write-Host "Testing $($case[0])..."
 $p=Start-Process -FilePath "$root/HEVCProbe.exe" -ArgumentList $case[1] -WorkingDirectory $root -WindowStyle Hidden -PassThru -RedirectStandardOutput "$report/$($case[0]).txt" -RedirectStandardError "$report/$($case[0])-ffmpeg.txt"
 # Windows PowerShell 5.1 must retain the process handle to expose ExitCode.
 $null=$p.Handle
 $finished=$p.WaitForExit(45000)
 if(-not $finished){$p.Kill();$p.WaitForExit();$status='TIMEOUT'}else{$p.WaitForExit();$status=if($p.ExitCode -eq 0){'PASS'}else{'FAIL'}}
 $results+=[pscustomobject]@{Test=$case[0];Arguments=$case[1];Result=$status;ExitCode=$p.ExitCode}
}
$results|Export-Csv "$report/summary.csv" -NoTypeInformation
$results|Format-Table -AutoSize
Write-Host "Reports saved in $report"
