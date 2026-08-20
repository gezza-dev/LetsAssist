[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$manifest = Join-Path $projectRoot 'native\crypto\Cargo.toml'
$abiTest = Join-Path $projectRoot 'artifacts\bin\LetsAssistCryptoCAbiTest.exe'
$pascalTest = Join-Path $projectRoot 'artifacts\bin\CryptoPascalTests.exe'
$securityAuditTest = Join-Path $projectRoot 'artifacts\bin\SecurityAuditTests.exe'

& cargo fmt --manifest-path $manifest -- --check
if ($LASTEXITCODE -ne 0) {
    throw 'LetsAssist crypto formatting check failed.'
}
& cargo clippy --manifest-path $manifest --locked --all-targets -- -D warnings
if ($LASTEXITCODE -ne 0) {
    throw 'LetsAssist crypto lint check failed.'
}
& cargo test --manifest-path $manifest --locked
if ($LASTEXITCODE -ne 0) {
    throw 'LetsAssist crypto Rust tests failed.'
}

& (Join-Path $PSScriptRoot 'build-crypto.ps1')
& $abiTest
if ($LASTEXITCODE -ne 0) {
    throw 'LetsAssist crypto C ABI tests failed.'
}
& $pascalTest
if ($LASTEXITCODE -ne 0) {
    throw 'LetsAssist Pascal crypto binding tests failed.'
}
& $securityAuditTest
if ($LASTEXITCODE -ne 0) {
    throw 'LetsAssist local security audit tests failed.'
}
& (Join-Path $PSScriptRoot 'test-opaque-rfc.ps1')

Write-Host 'LetsAssist crypto tests: OK'
