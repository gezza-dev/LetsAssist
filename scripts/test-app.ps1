[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$binaryRoot = Join-Path $projectRoot 'artifacts\bin'
$application = Join-Path $binaryRoot 'LetsAssist.exe'
$msQuicLibrary = Join-Path $binaryRoot 'msquic.dll'
$msQuicOpenSslLibrary = Join-Path $binaryRoot 'msquic-openssl.dll'
$cryptoLibrary = Join-Path $binaryRoot 'letsassist_crypto.dll'
$remoteSessionTest = Join-Path $binaryRoot 'RemoteSessionFormTests.exe'
$formLayoutTest = Join-Path $binaryRoot 'FormLayoutTests.exe'
# The file the application actually writes. This said identity-v1.txt for a
# long time after the store moved to v2, and passed anyway on any machine that
# still had a v1 file left over from an older build: the check read a stale
# file and reported nothing. A machine with no history found it in one run.
$identityFile = Join-Path $env:LOCALAPPDATA 'LetsAssist\identity-v2.txt'
$process = $null

foreach ($requiredFile in @(
        $application,
        $msQuicLibrary,
        $msQuicOpenSslLibrary,
        $cryptoLibrary
        $remoteSessionTest
        $formLayoutTest
    )) {
    if (-not (Test-Path -LiteralPath $requiredFile -PathType Leaf)) {
        throw "Required artifact not found: $requiredFile"
    }
}

$taskOriginalLocal = $env:LOCALAPPDATA
$taskFixture = Join-Path $projectRoot ('artifacts/form-layout-data-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $taskFixture | Out-Null
try { $env:LOCALAPPDATA = $taskFixture; & $formLayoutTest } finally { $env:LOCALAPPDATA = $taskOriginalLocal }
if ($LASTEXITCODE -ne 0) {
    throw 'LetsAssist form layout tests failed.'
}

& $remoteSessionTest
if ($LASTEXITCODE -ne 0) {
    throw 'Dedicated remote session window tests failed.'
}
$applicationBytes = [System.IO.File]::ReadAllBytes($application)
$applicationText = [System.Text.Encoding]::UTF8.GetString($applicationBytes)
if (-not $applicationText.Contains('<dpiAwareness>PerMonitorV2, PerMonitor</dpiAwareness>')) {
    throw 'LetsAssist.exe does not contain the required per-monitor V2 DPI manifest.'
}
if (-not $applicationText.Contains('Media Foundation hardware H.264 capability:')) {
    throw 'LetsAssist.exe does not contain the hardware H.264 capability diagnostic.'
}
if (-not $applicationText.Contains('activated, %d asynchronous')) {
    throw 'LetsAssist.exe does not contain the hardware H.264 activation diagnostic.'
}
if (-not $applicationText.Contains('Windows Media Foundation H.264 software encoder')) {
    throw 'LetsAssist.exe does not contain the selected software encoder diagnostic.'
}
if (-not $applicationText.Contains('LetsAssistRemoteCursorOverlay')) {
    throw 'LetsAssist.exe does not contain the independent remote cursor overlay.'
}
if (-not $applicationText.Contains('LetsAssist - Remote assistance')) {
    throw 'LetsAssist.exe does not contain the dedicated remote assistance window.'
}
if (-not $applicationText.Contains('Full screen')) {
    throw 'LetsAssist.exe does not contain the remote full-screen control.'
}
if (-not $applicationText.Contains('Requesting remote control')) {
    throw 'LetsAssist.exe does not ask for remote control on its own once the session is ready.'
}
if (-not $applicationText.Contains('VIDEO_RECEIVER_FEEDBACK')) {
    throw 'LetsAssist.exe does not contain authenticated adaptive video feedback.'
}
if (-not $applicationText.Contains('Assistant presenter worker:')) {
    throw 'LetsAssist.exe does not contain low-latency presenter telemetry.'
}
if (-not $applicationText.Contains('Remote cursor dimensions are invalid')) {
    throw 'LetsAssist.exe does not contain peer-native cursor metrics.'
}
function Invoke-ApplicationStartup {
    $startedProcess = $null
    try {
        $startedProcess = Start-Process `
            -FilePath $application `
            -WorkingDirectory $binaryRoot `
            -WindowStyle Hidden `
            -PassThru
        # Hardware discovery can take longer than two seconds on a busy machine.
        $taskStartupDeadline = [DateTime]::UtcNow.AddSeconds(30)
        do {
            Start-Sleep -Milliseconds 100
            $startedProcess.Refresh()
        } while (-not $startedProcess.HasExited -and $startedProcess.MainWindowHandle -eq 0 -and [DateTime]::UtcNow -lt $taskStartupDeadline)
        $startedProcess.Refresh()
        if ($startedProcess.HasExited) {
            throw "LetsAssist exited during startup with code $($startedProcess.ExitCode)"
        }
        if (-not $startedProcess.CloseMainWindow()) {
            throw 'LetsAssist main window could not be closed normally.'
        }
        if (-not $startedProcess.WaitForExit(5000)) {
            throw 'LetsAssist did not exit within five seconds.'
        }
        return $startedProcess
    }
    catch {
        if ($startedProcess -and -not $startedProcess.HasExited) {
            Stop-Process -Id $startedProcess.Id -Force
        }
        throw
    }
}

try {
    $process = Invoke-ApplicationStartup
    if (-not (Test-Path -LiteralPath $identityFile -PathType Leaf)) {
        throw 'LetsAssist did not create its persistent identity file.'
    }
    $identityLines = @(Get-Content -LiteralPath $identityFile)
    if ($identityLines.Count -lt 2) {
        throw 'LetsAssist identity file is incomplete.'
    }
    # Named, so that the next time the store changes shape this fails here
    # rather than reading whatever happens to be on the second line. The
    # version is deliberately not pinned: the store reads more than one.
    if ($identityLines[0] -notmatch '^LETSASSIST-IDENTITY-\d+$') {
        throw "LetsAssist identity file is not one: $($identityLines[0])"
    }
    $deviceId = $identityLines[1]
    if ($deviceId -notmatch '^\d{3} \d{3} \d{3}$') {
        throw 'LetsAssist identity file contains an invalid device ID.'
    }
    # The certificate is named after the key identity on the third line, not
    # after the nine digits on the second. Those two parted company when the
    # rendezvous began assigning the number: a locator the server may rotate
    # cannot name a credential that has to outlive it. This still built the
    # subject from the number, and only ever agreed with reality on a machine
    # old enough to predate the split.
    $keyIdentity = $identityLines[2]
    if ($keyIdentity -notmatch '^[0-9a-f]{32}$') {
        throw "LetsAssist identity file contains an invalid key identity: $keyIdentity"
    }
    $subject = "CN=LetsAssist $keyIdentity"
    $certificates = @(Get-ChildItem Cert:\CurrentUser\My |
        Where-Object Subject -eq $subject)
    if ($certificates.Count -ne 1 -or -not $certificates[0].HasPrivateKey) {
        throw 'LetsAssist did not create exactly one usable managed TLS certificate.'
    }
    $firstThumbprint = $certificates[0].Thumbprint

    $process = Invoke-ApplicationStartup
    $certificates = @(Get-ChildItem Cert:\CurrentUser\My |
        Where-Object Subject -eq $subject)
    if ($certificates.Count -ne 1 -or
        $certificates[0].Thumbprint -ne $firstThumbprint) {
        throw 'LetsAssist did not reuse its managed TLS certificate.'
    }
    Write-Host 'LetsAssist proportional remote window, quality-safe adaptive video, peer-native cursor metrics, per-monitor V2 manifest, GUI startup, managed certificate reuse, and clean shutdown: OK'
}
finally {
    if ($process -and -not $process.HasExited) {
        Stop-Process -Id $process.Id -Force
    }
}
