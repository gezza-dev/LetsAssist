[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$binaryRoot = Join-Path $projectRoot 'artifacts\bin'
$testExecutable = Join-Path $binaryRoot 'MsQuicAbiTests.exe'
$integrationExecutable = Join-Path $binaryRoot 'MsQuicSessionIntegrationTests.exe'
$videoPipelineExecutable = Join-Path $binaryRoot 'VideoSessionPipelineTests.exe'
$cAbiExecutable = Join-Path $binaryRoot 'LetsAssistMsQuicCAbi.exe'
$msQuicLibrary = Join-Path $binaryRoot 'msquic.dll'
$identityFile = Join-Path $env:LOCALAPPDATA 'LetsAssist\identity-v1.txt'
$certificate = $null
$udpReservation = $null

foreach ($requiredFile in @(
        $testExecutable,
        $integrationExecutable,
        $videoPipelineExecutable,
        $cAbiExecutable,
        $msQuicLibrary
    )) {
    if (-not (Test-Path -LiteralPath $requiredFile -PathType Leaf)) {
        throw "Required artifact not found: $requiredFile"
    }
}

& $testExecutable $msQuicLibrary
if ($LASTEXITCODE -ne 0) {
    throw 'MsQuic ABI/runtime test failed.'
}

& $cAbiExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'MsQuic C ABI/runtime test failed.'
}

& $videoPipelineExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'Video session pipeline test failed.'
}

try {
    if (-not (Test-Path -LiteralPath $identityFile -PathType Leaf)) {
        throw 'Managed identity is missing; run test-app.ps1 before test-network.ps1.'
    }
    $identityLines = @(Get-Content -LiteralPath $identityFile)
    if ($identityLines.Count -lt 2 -or
        $identityLines[1] -notmatch '^\d{3} \d{3} \d{3}$') {
        throw 'Managed identity is invalid; run test-app.ps1 before test-network.ps1.'
    }
    $certificate = @(Get-ChildItem Cert:\CurrentUser\My |
        Where-Object Subject -eq "CN=LetsAssist $($identityLines[1])") |
        Select-Object -First 1
    if (-not $certificate -or -not $certificate.HasPrivateKey) {
        throw 'Managed TLS certificate is missing; run test-app.ps1 before test-network.ps1.'
    }
    $sha256 = [System.Security.Cryptography.SHA256]::Create()
    try {
        $certificateSha256 = ($sha256.ComputeHash($certificate.RawData) |
            ForEach-Object { $_.ToString('X2') }) -join ''
    }
    finally {
        $sha256.Dispose()
    }

    $udpReservation = [System.Net.Sockets.UdpClient]::new(0)
    $localEndPoint = [System.Net.IPEndPoint]$udpReservation.Client.LocalEndPoint
    $port = $localEndPoint.Port
    $udpReservation.Dispose()
    $udpReservation = $null

    & $integrationExecutable $msQuicLibrary $certificate.Thumbprint `
        $certificateSha256 $port
    if ($LASTEXITCODE -ne 0) {
        throw 'MsQuic session integration test failed.'
    }

    $udpReservation = [System.Net.Sockets.UdpClient]::new(0)
    $localEndPoint = [System.Net.IPEndPoint]$udpReservation.Client.LocalEndPoint
    $rejectionPort = $localEndPoint.Port
    $udpReservation.Dispose()
    $udpReservation = $null
    $wrongFingerprint = '0' * 64
    & $integrationExecutable $msQuicLibrary $certificate.Thumbprint `
        $wrongFingerprint $rejectionPort '--expect-certificate-rejection'
    if ($LASTEXITCODE -ne 0) {
        throw 'MsQuic certificate rejection test failed.'
    }

    $udpReservation = [System.Net.Sockets.UdpClient]::new(0)
    $localEndPoint = [System.Net.IPEndPoint]$udpReservation.Client.LocalEndPoint
    $authenticationRejectionPort = $localEndPoint.Port
    $udpReservation.Dispose()
    $udpReservation = $null
    & $integrationExecutable $msQuicLibrary $certificate.Thumbprint `
        $certificateSha256 $authenticationRejectionPort '--expect-auth-rejection'
    if ($LASTEXITCODE -ne 0) {
        throw 'MsQuic OPAQUE authentication rejection test failed.'
    }

    $udpReservation = [System.Net.Sockets.UdpClient]::new(0)
    $localEndPoint = [System.Net.IPEndPoint]$udpReservation.Client.LocalEndPoint
    $consentRejectionPort = $localEndPoint.Port
    $udpReservation.Dispose()
    $udpReservation = $null
    & $integrationExecutable $msQuicLibrary $certificate.Thumbprint `
        $certificateSha256 $consentRejectionPort '--expect-consent-rejection'
    if ($LASTEXITCODE -ne 0) {
        throw 'MsQuic local consent rejection test failed.'
    }
}
finally {
    if ($udpReservation) {
        $udpReservation.Dispose()
    }
}
