[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$manifest = Join-Path $projectRoot 'native\crypto\Cargo.toml'
$releaseRoot = Join-Path $projectRoot 'native\crypto\target\release'
$binaryRoot = Join-Path $projectRoot 'artifacts\bin'
$unitRoot = Join-Path $projectRoot 'artifacts\units'
$fpc = 'C:\lazarus\fpc\3.2.2\bin\x86_64-win64\fpc.exe'
$securityUnits = Join-Path $projectRoot 'src\security'

if (-not (Get-Command cargo -ErrorAction SilentlyContinue)) {
    throw 'Rust Cargo was not found in PATH.'
}

New-Item -ItemType Directory -Force -Path $binaryRoot, $unitRoot | Out-Null
$previousRustFlags = $env:RUSTFLAGS
try {
    $env:RUSTFLAGS = (($previousRustFlags, '-C target-feature=+crt-static') -join ' ').Trim()
    & cargo build --manifest-path $manifest --release --locked
    if ($LASTEXITCODE -ne 0) {
        throw 'LetsAssist crypto DLL build failed.'
    }
}
finally {
    if ($null -eq $previousRustFlags) {
        Remove-Item Env:RUSTFLAGS -ErrorAction SilentlyContinue
    }
    else {
        $env:RUSTFLAGS = $previousRustFlags
    }
}

Copy-Item -LiteralPath (Join-Path $releaseRoot 'letsassist_crypto.dll') `
    -Destination (Join-Path $binaryRoot 'letsassist_crypto.dll') -Force
& (Join-Path $PSScriptRoot 'build-crypto-abi.cmd')
if ($LASTEXITCODE -ne 0) {
    throw 'LetsAssist crypto C ABI test build failed.'
}

& $fpc '-B' '-Mobjfpc' '-Sh' "-Fu$securityUnits" "-FU$unitRoot" `
    "-FE$binaryRoot" (Join-Path $projectRoot 'tests\CryptoPascalTests.lpr')
if ($LASTEXITCODE -ne 0) {
    throw 'LetsAssist Pascal crypto binding test build failed.'
}

& $fpc '-B' '-Mobjfpc' '-Sh' "-Fu$securityUnits" "-FU$unitRoot" `
    "-FE$binaryRoot" (Join-Path $projectRoot 'tests\SecurityAuditTests.lpr')
if ($LASTEXITCODE -ne 0) {
    throw 'LetsAssist security audit test build failed.'
}

Write-Host "LetsAssist crypto artifacts built in $binaryRoot"
