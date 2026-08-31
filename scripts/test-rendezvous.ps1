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

# wrangler runs node, which runs workerd, and killing the process tree of the
# launcher has been observed to leave workerd behind still holding the port.
# A survivor serves the old Durable Object state, so the next run fails on a
# rate limit it never spent - which is a confusing way to learn that a process
# leaked. Whatever holds the port goes, before and after.
function Stop-PortHolder([int] $OnPort) {
    Get-NetTCPConnection -LocalPort $OnPort -State Listen -ErrorAction SilentlyContinue |
        ForEach-Object {
            Stop-Process -Id $_.OwningProcess -Force -ErrorAction SilentlyContinue
        }
}

# The conversation itself is proved against a stand-in transport, without a
# network or a Worker; only what needs the real thing runs below.
$clientTest = Join-Path $projectRoot 'artifacts\bin\RendezvousClientTests.exe'
$cryptoLibrary = Join-Path $projectRoot 'artifacts\bin\letsassist_crypto.dll'
if (Test-Path -LiteralPath $clientTest -PathType Leaf) {
    & $clientTest $cryptoLibrary
    if ($LASTEXITCODE -ne 0) {
        throw 'LetsAssist rendezvous client tests failed.'
    }
}

Stop-PortHolder $Port

Push-Location $worker
try {
    # A fresh log per run as well: the readiness check below looks for a line
    # in it, and a log left over from the previous run already has that line -
    # so the test would start before anything was listening.
    $log = Join-Path ([System.IO.Path]::GetTempPath()) ("letsassist-wrangler-" + [Guid]::NewGuid() + ".log")
    # A fresh state directory per run. wrangler dev keeps Durable Object storage
    # between runs, and locally there is no CF-Connecting-IP, so every caller
    # shares one bucket: without this the rate limiter refuses the second run
    # of the day for a reason that has nothing to do with the code.
    $state = Join-Path ([System.IO.Path]::GetTempPath()) ("letsassist-wrangler-" + [Guid]::NewGuid())
    $dev = Start-Process -FilePath 'npx.cmd' `
        -ArgumentList @('wrangler', 'dev', '--port', $Port, '--ip', '127.0.0.1', '--persist-to', $state) `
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

        # "Ready on" means the listener is up, not that the Worker will answer:
        # the first request is what makes wrangler build and load the bundle,
        # and against fresh storage that took longer than the client's fifteen
        # second timeout. Wait for an answer, which is the thing actually
        # depended on, rather than for a line in a log.
        $answering = $false
        foreach ($attempt in 1..60) {
            try {
                Invoke-WebRequest -Uri "http://127.0.0.1:$Port/" -Method Get `
                    -TimeoutSec 30 -SkipHttpErrorCheck -ErrorAction Stop | Out-Null
                $answering = $true
                break
            }
            catch {
                Start-Sleep -Milliseconds 1000
            }
        }
        if (-not $answering) {
            Get-Content $log -ErrorAction SilentlyContinue | Select-Object -Last 20
            throw 'The local rendezvous never answered a request.'
        }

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
        Stop-PortHolder $Port
        Start-Sleep -Milliseconds 500
        Remove-Item -LiteralPath $state -Recurse -Force -ErrorAction SilentlyContinue
    }
}
finally {
    Pop-Location
}
