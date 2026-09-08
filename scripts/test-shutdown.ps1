[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$binaryRoot = Join-Path $projectRoot 'artifacts/bin'
$unitRoot = Join-Path $projectRoot 'artifacts/units/shutdown'
New-Item -ItemType Directory -Force $unitRoot | Out-Null
$fpc = 'C:/lazarus/fpc/3.2.2/bin/x86_64-win64/fpc.exe'
$unitPaths = Get-ChildItem (Join-Path $projectRoot 'src') -Directory -Recurse |
    ForEach-Object { '-Fu' + $_.FullName }
& $fpc -B -Mobjfpc -Sh -dLCL -dLCLwin32 -dLETSASSIST_TEST_ACCESS @unitPaths `
    '-FuC:/lazarus/lcl/units/x86_64-win64/win32' `
    '-FuC:/lazarus/lcl/units/x86_64-win64' `
    '-FuC:/lazarus/components/lazutils/lib/x86_64-win64' `
    '-FuC:/lazarus/packager/units/x86_64-win64' `
    "-FU$unitRoot" "-FE$binaryRoot" (Join-Path $projectRoot 'tests/MainShutdownTests.lpr')
if ($LASTEXITCODE -ne 0) { throw 'Shutdown GUI test build failed.' }
& (Join-Path $binaryRoot 'MainShutdownTests.exe')
if ($LASTEXITCODE -ne 0) { throw 'Shutdown GUI tests failed.' }
& "$PSScriptRoot/build-rendezvous.ps1"
& (Join-Path $binaryRoot 'RendezvousClientTests.exe') (Join-Path $binaryRoot 'letsassist_crypto.dll')
if ($LASTEXITCODE -ne 0) { throw 'Rendezvous cancellation tests failed.' }
& "$PSScriptRoot/test-winhttp-cancellation.ps1"
