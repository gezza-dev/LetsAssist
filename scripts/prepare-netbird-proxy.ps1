$ErrorActionPreference='Stop'
$projectRoot=Split-Path -Parent $PSScriptRoot
$module='github.com/netbirdio/netbird@v0.77.1'
$metadata=(& go mod download -json $module | ConvertFrom-Json)
if($LASTEXITCODE -ne 0 -or -not $metadata.Dir){throw 'Cannot locate pinned NetBird source'}
$destination=Join-Path $projectRoot 'artifacts/netbird-proxy-source'
New-Item -ItemType Directory -Force $destination | Out-Null
robocopy $metadata.Dir $destination /E /COPY:DAT /R:0 /W:0 /NFL /NDL /NJH /NJS | Out-Null
if($LASTEXITCODE -ge 8){throw 'Cannot stage NetBird source'}
function Update-Source([string]$relative,[string]$before,[string]$after) {
 $file=Join-Path $destination $relative
 $body=[IO.File]::ReadAllText($file)
 if(-not $body.Contains($before)){throw "Pinned NetBird patch mismatch: $relative"}
 (Get-Item -LiteralPath $file).IsReadOnly=$false
 [IO.File]::WriteAllText($file,$body.Replace($before,$after),[Text.UTF8Encoding]::new($false))
}
$import='"github.com/netbirdio/netbird/util/letsassistproxy"'
foreach($file in @('client/grpc/dialer_generic.go','shared/relay/client/dialer/ws/ws.go','shared/relay/client/dialer/race_dialer.go','client/internal/peer/env.go')) {
 Update-Source $file 'import (' ("import (`n`t"+$import)
}
Update-Source 'client/grpc/dialer_generic.go' 'return dialer.DialContext(ctx, "tcp", addr)' 'return letsassistproxy.DialContext(ctx, "tcp", addr, dialer.DialContext)'
Update-Source 'client/grpc/dialer_generic.go' 'conn, err := nbnet.NewDialer().DialContext(ctx, "tcp", addr)' 'conn, err := letsassistproxy.DialContext(ctx, "tcp", addr, nbnet.NewDialer().DialContext)'
Update-Source 'shared/relay/client/dialer/ws/ws.go' 'c, err := customDialer.DialContext(ctx, network, addr)' 'c, err := letsassistproxy.DialContext(ctx, network, addr, customDialer.DialContext)'
Update-Source 'shared/relay/client/dialer/race_dialer.go' 'func (r *RaceDial) Dial(ctx context.Context) (net.Conn, error) {' @'
func (r *RaceDial) Dial(ctx context.Context) (net.Conn, error) {
 if letsassistproxy.Configured() {
  // A forward HTTP proxy cannot carry the QUIC relay transport.
  // Never silently fall back to a direct relay connection in proxy mode.
  for _, dfn := range r.dialerFns {
   if dfn.Protocol() == "ws" {
    attemptCtx, cancel := context.WithTimeout(ctx, r.connectionTimeout)
    defer cancel()
    r.log.Info("LetsAssist proxy: dialing relay via WebSocket")
    return dfn.Dial(attemptCtx, r.serverURL, r.serverName)
   }
  }
  return nil, fmt.Errorf("LetsAssist proxy requires a WebSocket relay dialer")
 }
'@
Update-Source 'client/internal/peer/env.go' 'func IsForceRelayed() bool {' "func IsForceRelayed() bool {`n`tif letsassistproxy.Configured() { return true }"
$overlay=Join-Path $destination 'util/letsassistproxy'
New-Item -ItemType Directory -Force $overlay | Out-Null
Copy-Item "$projectRoot/native/netbird/proxy-overlay/*.go" $overlay -Force
Write-Host 'Pinned NetBird proxy overlay prepared without modifying the module cache.'
