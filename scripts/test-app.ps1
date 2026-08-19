[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$binaryRoot = Join-Path $projectRoot 'artifacts\bin'
$application = Join-Path $binaryRoot 'LetsAssist.exe'
$msQuicLibrary = Join-Path $binaryRoot 'msquic.dll'
$cryptoLibrary = Join-Path $binaryRoot 'letsassist_crypto.dll'
$process = $null

foreach ($requiredFile in @($application, $msQuicLibrary, $cryptoLibrary)) {
    if (-not (Test-Path -LiteralPath $requiredFile -PathType Leaf)) {
        throw "Required artifact not found: $requiredFile"
    }
}
try {
    $process = Start-Process `
        -FilePath $application `
        -WorkingDirectory $binaryRoot `
        -WindowStyle Hidden `
        -PassThru
    Start-Sleep -Seconds 2
    $process.Refresh()
    if ($process.HasExited) {
        throw "LetsAssist exited during startup with code $($process.ExitCode)"
    }
    if (-not $process.CloseMainWindow()) {
        throw 'LetsAssist main window could not be closed normally.'
    }
    if (-not $process.WaitForExit(5000)) {
        throw 'LetsAssist did not exit within five seconds.'
    }
    Write-Host 'LetsAssist GUI startup and clean shutdown: OK'
}
finally {
    if ($process -and -not $process.HasExited) {
        Stop-Process -Id $process.Id -Force
    }
}
