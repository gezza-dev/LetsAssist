[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$fpc = 'C:\lazarus\fpc\3.2.2\bin\x86_64-win64\fpc.exe'
$artifactRoot = Join-Path $projectRoot 'artifacts'
$binaryRoot = Join-Path $artifactRoot 'bin'
$unitRoot = Join-Path $artifactRoot 'units'
$captureUnits = Join-Path $projectRoot 'src\capture'
$commonUnits = Join-Path $projectRoot 'src\common'
$inputUnits = Join-Path $projectRoot 'src\input'
$protocolUnits = Join-Path $projectRoot 'src\protocol'
$sessionUnits = Join-Path $projectRoot 'src\session'
$securityUnits = Join-Path $projectRoot 'src\security'
$videoUnits = Join-Path $projectRoot 'src\video'
$windowsUnits = Join-Path $projectRoot 'src\platform\windows'
$netbirdUnits = Join-Path $projectRoot 'src\platform\netbird'
$msquicUnits = Join-Path $projectRoot 'src\transport\msquic'

if (-not (Test-Path -LiteralPath $fpc -PathType Leaf)) {
    throw "Free Pascal compiler not found: $fpc"
}

New-Item -ItemType Directory -Force -Path $binaryRoot, $unitRoot | Out-Null

foreach ($testName in @(
    'ProtocolTests',
    'LanDiscoveryTests',
    'LanIdentityTests',
    'VideoBackendPolicyTests',
    'RecentTargetsTests',
    'ListeningPortTests',
    'SessionTests',
    'ConnectionStartTests',
    'SessionLifecycleTests',
    'InternetBootstrapTests',
    'InternetSessionCleanupTests',
    'InternetSessionPolicyTests',
    'HeartbeatTests',
    'EndpointTests',
    'IdentityDialTests',
    'ProcessMetricsTests',
    'IdentityStoreTests',
    'UnifiedSettingsTests',
    'ProxyApplyStateTests',
    'WallpaperTests',
    'FontSmoothingTests',
    'DesktopRedrawTests',
    'ElevationTests',
    'ClipboardSecurityTests',
    'SessionClipboardTests',
    'SessionCodecSelectionTests',
    'CodecFallbackChainTests',
    'SessionVideoQualityTests',
    'EventTimingTests',
    'ScreenResolutionTests',
    'ScreenCaptureResolutionTests',
    'SessionWallpaperTests',
    'VideoSenderAdaptationTests',
    'VideoSenderPressureTests',
    'VideoTransportPressureTests',
    'ScreenVideoProfileTests',
    'VideoEncoderDropStatisticsTests',
    'VideoEncoderOutputNotificationTests',
    'CaptureNotificationTests',
    'CaptureOutputSizeTests',
    'VideoReceiverControlTests',
    'SessionIndicatorPolicyTests',
    'LastResortLogTests',
    'WindowsFaultReportTests',
    'ProtectedSecretTests',
    'NetBirdSettingsTests',
    'AdmissionTests',
    'AdmissionSessionTests',
    'ReceiverRendezvousTests',
    'PublicReceiverTests',
    'NostrRelaySettingsTests',
    'NetworkCredentialTests',
    'OverlayNetworkTests',
    'OverlaySessionTests',
    'LogCompressionTests',
    'LogArchiveCompressionTransferTests',
    'LogArchiveIOTests',
    'LogArchiveTests',
    'LogArchiveWindowTests',
    'SessionLogTests',
    'LogShareTests',
    'LogMergeTests',
    'NetBirdApiTests',
    'NetBirdProvisionTests',
    'TransportStatusTests',
    'DisplayPreferenceTests',
    'LogPathsTests'
)) {
    $testOptions = @()
    if ($testName -eq 'ElevationTests') { $testOptions += '-dLETSASSIST_ELEVATION_TEST' }
    & $fpc @testOptions `
        '-B' `
        '-Mobjfpc' `
        '-Sh' `
        "-Fu$captureUnits" `
        "-Fu$windowsUnits" `
        "-Fu$netbirdUnits" `
        "-Fu$commonUnits" `
        "-Fu$inputUnits" `
        "-Fu$protocolUnits" `
        "-Fu$sessionUnits" "-Fu$(Join-Path $projectRoot 'src\gui')" `
        "-Fu$msquicUnits" `
        "-Fu$securityUnits" `
        "-Fu$videoUnits" `
        "-FU$unitRoot" `
        "-FE$binaryRoot" `
        (Join-Path $projectRoot "tests\$testName.lpr")
    if ($LASTEXITCODE -ne 0) {
        throw "$testName build failed."
    }
}

Write-Host "Core artifacts built in $binaryRoot"
