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
$msQuicOpenSslLibrary = Join-Path $binaryRoot 'msquic-openssl.dll'
$platformCompatibilityExecutable = Join-Path $binaryRoot 'WindowsPlatformCompatibilityTests.exe'
$identityFile = Join-Path $env:LOCALAPPDATA 'LetsAssist\identity-v2.txt'
$certificate = $null
$ipv6Reservation = $null
$udpReservation = $null

foreach ($requiredFile in @(
        $testExecutable,
        $integrationExecutable,
        $videoPipelineExecutable,
        $cAbiExecutable,
        $msQuicLibrary,
        $msQuicOpenSslLibrary,
        $platformCompatibilityExecutable
    )) {
    if (-not (Test-Path -LiteralPath $requiredFile -PathType Leaf)) {
        throw "Required artifact not found: $requiredFile"
    }
}

& $testExecutable $msQuicLibrary
if ($LASTEXITCODE -ne 0) {
    throw 'MsQuic ABI/runtime test failed.'
}

& $testExecutable $msQuicOpenSslLibrary
if ($LASTEXITCODE -ne 0) {
    throw 'MsQuic OpenSSL ABI/runtime test failed.'
}

& $platformCompatibilityExecutable
if ($LASTEXITCODE -ne 0) {
    throw 'Windows platform compatibility test failed.'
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
    # Line 2 is the rendezvous locator the user reads out; line 3 is the key
    # identity that names this installation's certificate. The certificate is
    # found by the second, because the locator will be assigned by the
    # rendezvous server and may rotate.
    if ($identityLines.Count -lt 3 -or
        $identityLines[1] -notmatch '^\d{3} \d{3} \d{3}$' -or
        $identityLines[2] -notmatch '^[0-9a-f]{32}$') {
        throw 'Managed identity is invalid; run test-app.ps1 before test-network.ps1.'
    }
    $certificate = @(Get-ChildItem Cert:\CurrentUser\My |
        Where-Object Subject -eq "CN=LetsAssist $($identityLines[2])") |
        Select-Object -First 1
    if (-not $certificate -or -not $certificate.HasPrivateKey) {
        throw 'Managed TLS certificate is missing; run test-app.ps1 before test-network.ps1.'
    }
    # The OpenSSL path builds its certificate from this, so it takes the key
    # identity rather than the locator.
    $keyIdentity = $identityLines[2]
    $udpReservation = [System.Net.Sockets.UdpClient]::new(0)
    $localEndPoint = [System.Net.IPEndPoint]$udpReservation.Client.LocalEndPoint
    $port = $localEndPoint.Port
    $udpReservation.Dispose()
    $udpReservation = $null

    & $integrationExecutable $msQuicLibrary $certificate.Thumbprint $port '127.0.0.1'
    if ($LASTEXITCODE -ne 0) {
        throw 'MsQuic IPv4 session integration test failed.'
    }

    $udpReservation = [System.Net.Sockets.UdpClient]::new(0)
    $localEndPoint = [System.Net.IPEndPoint]$udpReservation.Client.LocalEndPoint
    $openSslPort = $localEndPoint.Port
    $udpReservation.Dispose()
    $udpReservation = $null
    & $integrationExecutable $msQuicOpenSslLibrary $keyIdentity $openSslPort `
        '127.0.0.1'
    if ($LASTEXITCODE -ne 0) {
      throw 'MsQuic OpenSSL PKCS#12 session integration test failed.'
    }

    $udpReservation = [System.Net.Sockets.UdpClient]::new(0)
    $localEndPoint = [System.Net.IPEndPoint]$udpReservation.Client.LocalEndPoint
    $schannelToOpenSslPort = $localEndPoint.Port
    $udpReservation.Dispose()
    $udpReservation = $null
    & $integrationExecutable $msQuicLibrary $certificate.Thumbprint `
        $schannelToOpenSslPort '127.0.0.1' '--client-library' `
        $msQuicOpenSslLibrary
    if ($LASTEXITCODE -ne 0) {
        throw 'MsQuic Schannel server to OpenSSL client test failed.'
    }

    $udpReservation = [System.Net.Sockets.UdpClient]::new(0)
    $localEndPoint = [System.Net.IPEndPoint]$udpReservation.Client.LocalEndPoint
    $openSslToSchannelPort = $localEndPoint.Port
    $udpReservation.Dispose()
    $udpReservation = $null
    & $integrationExecutable $msQuicOpenSslLibrary $keyIdentity `
        $openSslToSchannelPort '127.0.0.1' '--client-library' $msQuicLibrary
    if ($LASTEXITCODE -ne 0) {
        throw 'MsQuic OpenSSL server to Schannel client test failed.'
    }

    $ipv6Reservation = [System.Net.Sockets.UdpClient]::new(
        [System.Net.Sockets.AddressFamily]::InterNetworkV6)
    $ipv6Reservation.Client.Bind(
        [System.Net.IPEndPoint]::new([System.Net.IPAddress]::IPv6Loopback, 0))
    $ipv6EndPoint = [System.Net.IPEndPoint]$ipv6Reservation.Client.LocalEndPoint
    $ipv6Port = $ipv6EndPoint.Port
    $ipv6Reservation.Dispose()
    $ipv6Reservation = $null
    & $integrationExecutable $msQuicLibrary $certificate.Thumbprint $ipv6Port '::1'
    if ($LASTEXITCODE -ne 0) {
        throw 'MsQuic IPv6 session integration test failed.'
    }

    $udpReservation = [System.Net.Sockets.UdpClient]::new(0)
    $localEndPoint = [System.Net.IPEndPoint]$udpReservation.Client.LocalEndPoint
    $authenticationRejectionPort = $localEndPoint.Port
    $udpReservation.Dispose()
    $udpReservation = $null
    & $integrationExecutable $msQuicLibrary $certificate.Thumbprint `
        $authenticationRejectionPort 'localhost' '--expect-auth-rejection'
    if ($LASTEXITCODE -ne 0) {
        throw 'MsQuic OPAQUE authentication rejection test failed.'
    }

    $udpReservation = [System.Net.Sockets.UdpClient]::new(0)
    $localEndPoint = [System.Net.IPEndPoint]$udpReservation.Client.LocalEndPoint
    $consentRejectionPort = $localEndPoint.Port
    $udpReservation.Dispose()
    $udpReservation = $null
    & $integrationExecutable $msQuicLibrary $certificate.Thumbprint `
        $consentRejectionPort '127.0.0.1' '--expect-consent-rejection'
    if ($LASTEXITCODE -ne 0) {
        throw 'MsQuic local consent rejection test failed.'
    }
}
finally {
    if ($ipv6Reservation) {
        $ipv6Reservation.Dispose()
    }
    if ($udpReservation) {
        $udpReservation.Dispose()
    }
}
