$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
& "$PSScriptRoot/build-netbird.ps1"
Push-Location "$root/native/netbird"
try {
 & go test -race -timeout 90s ./...
 if($LASTEXITCODE -ne 0){throw 'Go rendezvous tests failed'}
 & go test -c ./quickrv -o "$root/artifacts/bin/QuickRendezvousFixture.exe"
 if($LASTEXITCODE -ne 0){throw 'Local process fixture build failed'}
}finally{Pop-Location}
$units=Join-Path $root 'artifacts/units/quick-tests'
New-Item -ItemType Directory -Force $units|Out-Null
$argsList=@('-Mobjfpc','-Sh',"-FU$units","-FE$root/artifacts/bin")
foreach($dir in @('common','security','session','platform/windows','platform/netbird')){$argsList+="-Fu$root/src/$dir"}
& 'C:/lazarus/fpc/3.2.2/bin/x86_64-win64/fpc.exe' @argsList "$root/tests/QuickRendezvousInteropTests.lpr"
if($LASTEXITCODE -ne 0){throw 'Pascal interoperability test build failed'}
& "$root/artifacts/bin/QuickRendezvousInteropTests.exe"
if($LASTEXITCODE -ne 0){throw 'Pascal interoperability test failed'}
& 'C:/lazarus/fpc/3.2.2/bin/x86_64-win64/fpc.exe' @argsList "$root/tests/RendezvousRouterTests.lpr"
if($LASTEXITCODE -ne 0){throw 'Rendezvous router test build failed'}
& "$root/artifacts/bin/RendezvousRouterTests.exe"
if($LASTEXITCODE -ne 0){throw 'Rendezvous router tests failed'}
