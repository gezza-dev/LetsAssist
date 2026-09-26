param([switch]$PublicNetwork)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
Push-Location $root
try {
 $fpc='C:/lazarus/fpc/3.2.2/bin/x86_64-win64/fpc.exe'
 foreach($name in @('NostrRelaySettingsTests','PublicRendezvousCodecTests','RendezvousRouterTests','AdmissionTests','PublicCancellationTests','PublicRendezvousProbe')) {
  & $fpc -B -Mobjfpc -Sh -Fusrc/session -Fusrc/platform/windows -Fusrc/common -Fusrc/security -Fusrc/protocol -Fusrc/transport -FUartifacts/units -FEartifacts/bin "tests/$name.lpr" > "artifacts/$name-build.log" 2>&1
  if($LASTEXITCODE -ne 0){throw "$name build failed; see artifacts/$name-build.log"}
 }
 foreach($name in @('NostrRelaySettingsTests','PublicRendezvousCodecTests','RendezvousRouterTests','AdmissionTests','PublicCancellationTests')) {
  & "artifacts/bin/$name.exe"
  if($LASTEXITCODE -ne 0){throw "$name failed"}
 }
 & artifacts/bin/PublicRendezvousProbe.exe fixture
 if($LASTEXITCODE -ne 0){throw 'Local fallback/loss/duplicate fixture failed'}
 & artifacts/bin/PublicRendezvousProbe.exe nostr-fixture
 if($LASTEXITCODE -ne 0){throw 'Nostr relay agreement/loss/reconnection fixture failed'}
 & artifacts/bin/PublicRendezvousProbe.exe nostr-disjoint
 if($LASTEXITCODE -ne 0){throw 'Custom lists without common relay failed ntfy fallback'}
 # Opt-in only: real public ntfy service has publication quotas.
 if($PublicNetwork) {
  foreach($mode in @('nostr','ntfy')) {
   & artifacts/bin/PublicRendezvousProbe.exe $mode
   if($LASTEXITCODE -ne 0){throw "Public $mode admission failed"}
  }
 }
} finally {Pop-Location}
