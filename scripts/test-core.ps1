[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
foreach ($testName in @(
    'ProtocolTests',
    'LanDiscoveryTests',
    'LanIdentityTests',
    'SessionTests',
    'ConnectionStartTests',
    'SessionLifecycleTests',
    'InternetBootstrapTests',
    'InternetSessionCleanupTests',
    'InternetSessionPolicyTests',
    'HeartbeatTests',
    'EndpointTests',
    'IdentityDialTests',
    'RecentTargetsTests',
    'ListeningPortTests',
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
    $testExecutable = Join-Path $projectRoot "artifacts\bin\$testName.exe"
    if (-not (Test-Path -LiteralPath $testExecutable -PathType Leaf)) {
        throw "Test executable not found: $testExecutable"
    }
    & $testExecutable
    if ($LASTEXITCODE -ne 0) {
        throw "$testName failed."
    }
}

& (Join-Path $projectRoot "artifacts/bin/LogArchiveTests.exe") --compressed
if ($LASTEXITCODE -ne 0) { throw "Compressed LogArchiveTests failed." }
