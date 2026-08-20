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
    $certificate = New-SelfSignedCertificate `
        -Subject 'CN=localhost' `
        -DnsName 'localhost' `
        -CertStoreLocation 'Cert:\CurrentUser\My' `
        -KeyAlgorithm RSA `
        -KeyLength 2048 `
        -HashAlgorithm SHA256 `
        -NotAfter (Get-Date).AddDays(1) `
        -FriendlyName 'LetsAssist 0.3.10 temporary integration certificate'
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
    if ($certificate) {
        $certificatePath = "Cert:\CurrentUser\My\$($certificate.Thumbprint)"
        if (Test-Path -LiteralPath $certificatePath) {
            Remove-Item -LiteralPath $certificatePath -Force
        }
    }
}
