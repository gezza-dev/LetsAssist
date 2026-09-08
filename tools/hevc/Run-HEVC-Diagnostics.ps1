[CmdletBinding()]
param([string]$ReportDirectory = '', [int]$ProbeTimeoutSeconds = 90, [switch]$DynamicOnly)
$ErrorActionPreference = 'Stop'
if ($ProbeTimeoutSeconds -lt 5 -or $ProbeTimeoutSeconds -gt 120) { throw 'Timeout must be between 5 and 120 seconds.' }
$exe = Join-Path $PSScriptRoot 'HevcProbe.exe'
if (-not (Test-Path -LiteralPath $exe)) { throw 'HevcProbe.exe is missing. Extract the entire diagnostic package first.' }
if (-not $ReportDirectory) {
    $ReportDirectory = Join-Path $PSScriptRoot ('Reports/' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [Guid]::NewGuid().ToString('N').Substring(0,8))
}
New-Item -ItemType Directory -Force $ReportDirectory | Out-Null
$ReportDirectory = (Resolve-Path -LiteralPath $ReportDirectory).Path
$tests = [Collections.Generic.List[object]]::new()
$fixtures = [Collections.Generic.List[object]]::new()
$counter = 0

function Invoke-Probe([string[]]$ProbeArguments) {
    $script:counter++
    $prefix = Join-Path $ReportDirectory ('probe-' + $script:counter.ToString('000'))
    $outFile = $prefix + '.json'; $errFile = $prefix + '.stderr.txt'
    $quoted = foreach ($value in $ProbeArguments) {
        if ($value.Contains('"')) { throw 'Unsupported quote in argument.' }
        '"' + $value + '"'
    }
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $process = Start-Process -FilePath $exe -ArgumentList ($quoted -join ' ') -WindowStyle Hidden -PassThru -RedirectStandardOutput $outFile -RedirectStandardError $errFile
    $nativeHandle = $process.Handle # Retain the exit status even for short-lived children.
    $timedOut = $false
    try {
        if (-not $process.WaitForExit($ProbeTimeoutSeconds * 1000)) {
            $timedOut = $true
            $process.Kill()
            $process.WaitForExit()
        }
        $parsed = $null; $parseError = ''
        try { $parsed = Get-Content -LiteralPath $outFile -Raw -Encoding UTF8 | ConvertFrom-Json }
        catch { $parseError = $_.Exception.Message }
        $result = [ordered]@{arguments=$ProbeArguments; timedOut=$timedOut; exitCode=$process.ExitCode; wallMilliseconds=$watch.ElapsedMilliseconds; result=$parsed; parseError=$parseError; outputFile=(Split-Path $outFile -Leaf)}
        $result.probeExecutable = Split-Path $exe -Leaf
        $tests.Add($result)
        return $result
    } finally { $process.Dispose() }
}

$report = [ordered]@{
    schema=1; tool='LetsAssist HEVC diagnostics'; createdUtc=[DateTime]::UtcNow.ToString('o')
    probeVersion=4; dynamicOnly=[bool]$DynamicOnly
    computer=$env:COMPUTERNAME; architecture=$env:PROCESSOR_ARCHITECTURE
    applicationBaseline='0.3.217'; tests=$tests
    scope='Synthetic CPU-NV12 functional probe. No screen capture. Not a D3D11 performance or B-frame conformance test.'
}
try {
    Write-Host 'Collecting Windows and graphics information...'
    try { $report.os = Get-CimInstance Win32_OperatingSystem | Select-Object Caption,Version,BuildNumber,OSArchitecture }
    catch { $report.osError = $_.Exception.Message }
    try { $report.graphics = @(Get-CimInstance Win32_VideoController | Select-Object Name,PNPDeviceID,DriverVersion,DriverDate,VideoProcessor) }
    catch { $report.graphicsError = $_.Exception.Message }
    try { $report.hevcPackages = @(Get-AppxPackage -Name '*HEVC*' | Select-Object Name,Version,Architecture) }
    catch { $report.packageQueryError = $_.Exception.Message }
    $inventory = Invoke-Probe @('inventory')
    if ($inventory.timedOut -or $inventory.exitCode -ne 0 -or -not $inventory.result) { throw 'Codec inventory failed; see probe output.' }
    $report.inventory = $inventory.result
    $hevcExe = $exe
    foreach ($codec in @('HEVC','H264')) {
    if ($codec -eq 'H264') {
        $exe = Join-Path $PSScriptRoot 'H264ControlProbe.exe'
        if (-not (Test-Path -LiteralPath $exe)) { throw 'H264ControlProbe.exe missing; extract the complete v4 package.' }
        $inventory = Invoke-Probe @('inventory')
        if ($inventory.timedOut -or $inventory.exitCode -ne 0 -or -not $inventory.result) { throw 'H264 inventory failed.' }
        $report.h264ControlInventory = $inventory.result
    }
    $seenHardware = @{}
    foreach ($encoder in @($inventory.result.encoders | Where-Object { $_.hardware_mft -or $codec -eq 'H264' })) {
        $key = "$($encoder.clsid)|$($encoder.hardware_url)|$($encoder.name)"
        if ($seenHardware.ContainsKey($key)) { continue }
        $seenHardware[$key] = $true
        foreach ($size in @(@(1920,1080),@(3840,2160))) {
            foreach ($mode in @('cbr','cbr-before')) {
                Write-Host "$codec dynamic bitrate $mode $($size[0])x$($size[1]): $($encoder.name)"
                $null = Invoke-Probe @('dynamic',[string]$encoder.index,[string]$size[0],[string]$size[1],$mode)
            }
        }
    }
    }
    $exe = $hevcExe
    $inventory = @{result=$report.inventory}
    if ($DynamicOnly) { return }
    foreach ($encoder in @($inventory.result.encoders)) {
        foreach ($size in @(@(1920,1080),@(3840,2160))) {
            $w=$size[0]; $h=$size[1]
            Write-Host "Encoding synthetic ${w}x${h}: $($encoder.name) [$($encoder.index)]"
            $fixture = Join-Path $ReportDirectory "encoder-$($encoder.index)-${w}x${h}.hevcprobe"
            $run = Invoke-Probe @('encode',[string]$encoder.index,[string]$w,[string]$h,$fixture)
            if (-not $run.timedOut -and $run.exitCode -eq 0 -and $run.result.success -and (Test-Path -LiteralPath $fixture)) {
                $fixtures.Add(@{path=$fixture; width=$w; height=$h; source='local encoder'; sha256=(Get-FileHash -LiteralPath $fixture -Algorithm SHA256).Hash})
            }
        }
    }
    # Bundled synthetic streams also test decoders on machines without an encoder.
    foreach ($fixture in @(Get-ChildItem (Join-Path $PSScriptRoot 'Fixtures') -Filter '*.hevcprobe' -ErrorAction SilentlyContinue)) {
        $fixtures.Add(@{path=$fixture.FullName; width=0; height=0; source='bundled synthetic'; sha256=(Get-FileHash -LiteralPath $fixture.FullName -Algorithm SHA256).Hash})
    }
    foreach ($decoder in @($inventory.result.decoders)) {
        foreach ($fixture in $fixtures) {
            Write-Host "Decoding synthetic stream: $($decoder.name) [$($decoder.index)]"
            $null = Invoke-Probe @('decode',[string]$decoder.index,'0','0',$fixture.path)
        }
    }
    $report.fixtures = @($fixtures.ToArray())
    $report.decoderTestSkipped = (@($inventory.result.decoders).Count -eq 0 -or $fixtures.Count -eq 0)
} catch { $report.collectionError = $_.Exception.Message; Write-Warning $_.Exception.Message }
finally {
    $report | ConvertTo-Json -Depth 15 | Set-Content (Join-Path $ReportDirectory 'report.json') -Encoding UTF8
    $summary = @(
        'LetsAssist HEVC diagnostics',
        ('Computer: ' + $env:COMPUTERNAME),
        ('Report: ' + $ReportDirectory),
        ('Probes: ' + $tests.Count),
        ('Timeouts: ' + @($tests | Where-Object { $_.timedOut }).Count),
        'Read report.json for per-codec enumeration, activation, configuration and functional results.',
        'Encoder output alone does not establish bitstream validity: inspect decoder pattern verification.',
        'Hardware MFT enumeration is distinct from measured GPU acceleration; this probe uses CPU NV12 buffers.',
        'No production codec selection was changed. No codec or driver was installed.'
    )
    $summary | Set-Content (Join-Path $ReportDirectory 'README.txt') -Encoding UTF8
    Write-Host "Diagnostics finished. Send this report folder: $ReportDirectory"
}
