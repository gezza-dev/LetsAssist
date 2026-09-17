$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$work=Join-Path $root 'artifacts/cloudflared-2026.9.1'
New-Item -ItemType Directory -Force $work|Out-Null
$binary=Join-Path $work 'cloudflared.exe'
$sha='2837888cc0f5d58f15b6dc478376de90b4d3ba5241c7947455d1e0a0df429712'
if(-not(Test-Path $binary)){
 Invoke-WebRequest 'https://github.com/cloudflare/cloudflared/releases/download/2026.9.1/cloudflared-windows-amd64.exe' -OutFile $binary
}
if((Get-FileHash $binary -Algorithm SHA256).Hash -ne $sha){throw 'cloudflared SHA256 mismatch'}
Invoke-WebRequest 'https://raw.githubusercontent.com/cloudflare/cloudflared/2026.9.1/LICENSE' -OutFile (Join-Path $work 'cloudflared-LICENSE.txt')
Invoke-WebRequest 'https://raw.githubusercontent.com/gorilla/websocket/v1.5.3/LICENSE' -OutFile (Join-Path $work 'gorilla-websocket-LICENSE.txt')
Copy-Item $binary (Join-Path $root 'artifacts/bin/cloudflared.exe')
& $binary --version
if($LASTEXITCODE -ne 0){throw 'cloudflared version check failed'}
