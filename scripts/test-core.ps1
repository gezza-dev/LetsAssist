[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
foreach ($testName in @(
    'ProtocolTests',
    'SessionTests',
    'HeartbeatTests',
    'EndpointTests',
    'ProcessMetricsTests',
    'IdentityStoreTests',
    'ClipboardSecurityTests',
    'LastResortLogTests',
    'WindowsFaultReportTests',
    'ProtectedSecretTests',
    'NetBirdSettingsTests',
    'AdmissionTests',
    'NetworkCredentialTests',
    'OverlayNetworkTests',
    'LogArchiveTests',
    'LogArchiveWindowTests',
    'SessionLogTests',
    'LogShareTests',
    'LogMergeTests',
    'NetBirdApiTests',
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
