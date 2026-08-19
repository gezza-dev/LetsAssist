[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$lockFile = Join-Path $projectRoot 'dependencies\opaque-ke.lock.json'
$dependency = Get-Content -LiteralPath $lockFile -Raw | ConvertFrom-Json
$sourceRoot = Join-Path $projectRoot 'artifacts\deps\opaque-ke-v4.0.1-source'

if (-not (Test-Path -LiteralPath (Join-Path $sourceRoot '.git') -PathType Container)) {
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $sourceRoot) | Out-Null
    & git clone --quiet --branch $dependency.sourceTag --depth 1 `
        $dependency.sourceRepository $sourceRoot
    if ($LASTEXITCODE -ne 0) {
        throw 'Unable to fetch the pinned opaque-ke source.'
    }
}

$actualCommit = (& git -C $sourceRoot rev-parse HEAD).Trim()
if ($LASTEXITCODE -ne 0 -or $actualCommit -ne $dependency.sourceCommit) {
    throw "opaque-ke source commit mismatch: expected $($dependency.sourceCommit), got $actualCommit"
}

& cargo test --manifest-path (Join-Path $sourceRoot 'Cargo.toml') `
    --lib 'tests::test_opaque_vectors::tests'
if ($LASTEXITCODE -ne 0) {
    throw 'opaque-ke RFC 9807 vector test failed.'
}

Write-Host 'opaque-ke RFC 9807 vectors: OK'
