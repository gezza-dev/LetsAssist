[CmdletBinding()]
param([switch]$DeliveryOnly)

$ErrorActionPreference = 'Stop'
# A nonzero probe result is evidence to record, not a reason to lose the
# remaining results. The script still exits nonzero when any assertion fails.
$PSNativeCommandUseErrorActionPreference = $false
$projectRoot = Split-Path -Parent $PSScriptRoot
$fpc = 'C:\lazarus\fpc\3.2.2\bin\x86_64-win64\fpc.exe'
if (-not (Test-Path -LiteralPath $fpc -PathType Leaf)) {
    throw "Free Pascal compiler not found: $fpc"
}
$runRoot = Join-Path $projectRoot ('artifacts\video-static-diagnostics\' +
    (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Path $runRoot | Out-Null
$unitPaths = @('capture', 'common', 'input', 'protocol', 'security',
    'session', 'video', 'transport\msquic', 'platform\windows')
$results = @()
$anyFailure = $false
foreach ($testName in @('VideoEncodingTests', 'AsyncVideoDecoderTests',
    'LatestVideoFrameTests', 'VideoProtocolTests', 'VideoStaticDesktopTests')) {
    $testRoot = Join-Path $runRoot $testName
    New-Item -ItemType Directory -Path $testRoot | Out-Null
    $arguments = @('-B', '-Mobjfpc', '-Sh', '-gl', "-FU$testRoot", "-FE$testRoot")
    foreach ($relative in $unitPaths) {
        $arguments += '-Fu' + (Join-Path $projectRoot ('src\' + $relative))
    }
    $arguments += Join-Path $projectRoot ('tests\' + $testName + '.lpr')
    $buildLog = Join-Path $testRoot 'build.log'
    & $fpc @arguments *> $buildLog
    $buildExit = $LASTEXITCODE
    if ($buildExit -ne 0) {
        Get-Content -LiteralPath $buildLog
        throw "Build failed for $testName; see $buildLog"
    }
    $testLog = Join-Path $testRoot 'test.log'
    $testArguments = @()
    if ($DeliveryOnly -and $testName -eq 'VideoStaticDesktopTests') {
        $testArguments += '--delivery-only'
    }
    & (Join-Path $testRoot ($testName + '.exe')) @testArguments *> $testLog
    $testExit = $LASTEXITCODE
    Get-Content -LiteralPath $testLog
    $results += [pscustomobject]@{
        Test = $testName
        ExitCode = $testExit
        Log = $testLog
    }
    if ($testExit -ne 0) { $anyFailure = $true }
}
$versionPath = Join-Path $projectRoot 'src\common\LetsAssistVersion.pas'
$versionMatch = Select-String -LiteralPath $versionPath -Pattern "LETSASSIST_VERSION\s*=\s*'([^']+)'" |
    Select-Object -First 1
$report = [pscustomobject]@{
    Commit = (git -C $projectRoot rev-parse HEAD)
    Branch = (git -C $projectRoot branch --show-current)
    SourceVersion = $versionMatch.Matches[0].Groups[1].Value
    DeliveryOnly = [bool]$DeliveryOnly
    Scope = 'Synthetic behavioral tests; no GUI launch, network session, DXGI or H.264 driver test.'
    Results = $results
}
$report | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $runRoot 'results.json')
Write-Host "Diagnostic evidence: $runRoot"
if ($anyFailure) { exit 1 }
exit 0
