param([switch]$LiveSynology)
$ErrorActionPreference='Stop'
$projectRoot=Split-Path -Parent $PSScriptRoot
$savedProxy=$env:LETSASSIST_HTTP_PROXY
$savedLive=$env:LETSASSIST_PROXY_LIVE
try {
 $env:LETSASSIST_HTTP_PROXY=$null
 $env:LETSASSIST_PROXY_LIVE=$null
 & "$PSScriptRoot/prepare-netbird-proxy.ps1"
 Push-Location "$projectRoot/native/netbird"
 try {
  & go test -timeout 90s ./...
  if($LASTEXITCODE -ne 0){throw 'NetBird proxy tests failed'}
  if($LiveSynology){
   $env:LETSASSIST_HTTP_PROXY='http://192.168.178.3:3128'
   $env:LETSASSIST_PROXY_LIVE='1'
   & go test -timeout 30s -run '^TestLiveProxyGRPC$' -v .
   if($LASTEXITCODE -ne 0){throw 'Live gRPC proxy probe failed'}
  }
 } finally {Pop-Location}
 foreach($program in @('ProxySettingsTests','ProxyTransportProbe')) {
  & C:/lazarus/fpc/3.2.2/bin/x86_64-win64/fpc.exe -B "-Fu$projectRoot/src/common" "-Fu$projectRoot/src/session" "-Fu$projectRoot/src/platform/windows" "-FU$projectRoot/artifacts/units" "-FE$projectRoot/artifacts/bin" "$projectRoot/tests/$program.lpr"
  if($LASTEXITCODE -ne 0){throw "$program compilation failed"}
 }
 & "$projectRoot/artifacts/bin/ProxySettingsTests.exe"
 if($LASTEXITCODE -ne 0){throw 'Pascal proxy validation failed'}
 if($LiveSynology){
  & "$projectRoot/artifacts/bin/ProxyTransportProbe.exe" 'https://example.com/'
  if($LASTEXITCODE -ne 0){throw 'Live WinHTTP proxy probe failed'}
 }
} finally {
 $env:LETSASSIST_HTTP_PROXY=$savedProxy
 $env:LETSASSIST_PROXY_LIVE=$savedLive
}
