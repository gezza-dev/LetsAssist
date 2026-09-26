[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
foreach ($testName in @(
    'ProtocolTests',
    'LanDiscoveryTests',
    'LanIdentityTests',
    'SessionTests',
    'HeartbeatTests',
    'EndpointTests',
    'IdentityDialTests',
    'RecentTargetsTests',
    'ListeningPortTests',
    'ProcessMetricsTests',
    'IdentityStoreTests',
    'UnifiedSettingsTests',
    'WallpaperTests',
    'FontSmoothingTests',
    'DesktopRedrawTests',
    'ElevationTests',
    'ClipboardSecurityTests',
    'LastResortLogTests',
    'WindowsFaultReportTests',
    'ProtectedSecretTests',
    'NetBirdSettingsTests',
    'AdmissionTests',
    'AdmissionSessionTests',
    'PublicReceiverTests',
    'NostrRelaySettingsTests',
    'NetworkCredentialTests',
    'OverlayNetworkTests',
    'OverlaySessionTests',
    'LogCompressionTests',
    'LogArchiveCompressionTransferTests',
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
