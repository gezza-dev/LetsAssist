[CmdletBinding()]
param(
    [int] $Port = 8787
)

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$worker = Join-Path $projectRoot 'cloud\rendezvous'
$test = Join-Path $projectRoot 'artifacts\bin\RendezvousTransportTests.exe'

# The Worker's own tests run inside workerd and prove the rendezvous. This
# proves the other half - that the Pascal client can actually speak to it - so
# it runs the real Worker and the real WinHTTP binding against each other. A
# mock of WinHTTP would only prove the mock works.
if (-not (Get-Command node -ErrorAction SilentlyContinue)) {
    throw 'Node was not found in PATH. It is needed to run the rendezvous locally.'
}
if (-not (Test-Path -LiteralPath $test -PathType Leaf)) {
    throw "Rendezvous transport test not found: $test. Run scripts\build-rendezvous.ps1 first."
}

Push-Location $worker
try {
    $log = Join-Path ([System.IO.Path]::GetTempPath()) 'letsassist-wrangler-dev.log'
    $dev = Start-Process -FilePath 'npx.cmd' `
        -ArgumentList @('wrangler', 'dev', '--port', $Port, '--ip', '127.0.0.1') `
        -RedirectStandardOutput $log -RedirectStandardError "$log.err" `
        -PassThru -WindowStyle Hidden
    try {
        $ready = $false
        foreach ($attempt in 1..60) {
            Start-Sleep -Milliseconds 1000
            if ((Test-Path $log) -and (Select-String -Path $log -Pattern 'Ready on' -Quiet)) {
                $ready = $true
                break
            }
            if ($dev.HasExited) {
                break
            }
        }
        if (-not $ready) {
            Get-Content $log -ErrorAction SilentlyContinue | Select-Object -Last 20
            throw 'The local rendezvous did not become ready.'
        }

        $cryptoLibrary = Join-Path $projectRoot 'artifacts\bin\letsassist_crypto.dll'
        & $test "http://127.0.0.1:$Port" $cryptoLibrary
        if ($LASTEXITCODE -ne 0) {
            throw 'LetsAssist rendezvous transport tests failed.'
        }
    }
    finally {
        if (-not $dev.HasExited) {
            # wrangler runs workerd as a child, so the tree has to go.
            & taskkill /F /T /PID $dev.Id 2>&1 | Out-Null
        }
    }
}
finally {
    Pop-Location
}
