$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$folder = Join-Path $root ('artifacts/winhttp-cancel-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force $folder | Out-Null
Push-Location $root
$marker = Join-Path $folder 'request-arrived-'
$portFile = Join-Path $folder 'server-port.txt'
$job = Start-Job -ArgumentList $portFile,$marker -ScriptBlock {
 param($portFile,$marker)
 $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
 $listener.Start()
 [IO.File]::WriteAllText($portFile,[string]$listener.LocalEndpoint.Port)
 try {
  foreach($i in 1..3) {
   $client = $listener.AcceptTcpClient()
   try {
    $stream = $client.GetStream()
    $stream.ReadTimeout = 10000
    $request = ''
    while(-not $request.EndsWith("`r`n`r`n")) { $b = $stream.ReadByte(); if($b -lt 0){throw 'Early close'}; $request += [char]$b }
    [IO.File]::WriteAllText($marker+$i,'received')
    Start-Sleep -Milliseconds 2000
    if($i -eq 2) {
      $responseText = "HTTP/1.1 200 OK`r`nContent-Length: 0`r`nConnection: close`r`n`r`n"
    } else {
      if($request -notmatch '(?im)^Sec-WebSocket-Key:\s*(\S+)'){throw 'Missing WebSocket key'}
      $key = $Matches[1] + '258EAFA5-E914-47DA-95CA-C5AB0DC85B11'
      $sha = [Security.Cryptography.SHA1]::Create()
      try { $accept = [Convert]::ToBase64String($sha.ComputeHash([Text.Encoding]::ASCII.GetBytes($key))) }
      finally { $sha.Dispose() }
      $responseText = "HTTP/1.1 101 Switching Protocols`r`nUpgrade: websocket`r`nConnection: Upgrade`r`nSec-WebSocket-Accept: $accept`r`n`r`n"
    }
    $response = [Text.Encoding]::ASCII.GetBytes($responseText)
    $stream.Write($response,0,$response.Length)
    Start-Sleep -Milliseconds 250
   } finally { $client.Dispose() }
  }
 } finally { $listener.Stop() }
}
try {
 $deadline = [DateTime]::UtcNow.AddSeconds(10)
 while(-not (Test-Path -LiteralPath $portFile)) { if([DateTime]::UtcNow -gt $deadline){throw 'Local server startup timed out'}; Start-Sleep -Milliseconds 50 }
 & C:/lazarus/fpc/3.2.2/bin/x86_64-win64/fpc.exe -B -Mobjfpc -Sh -Fusrc/session -Fusrc/platform/windows -Fusrc/common "-FU$folder" "-FE$folder" tests/WinHttpCancellationTests.lpr
 if($LASTEXITCODE -ne 0){throw 'Build failed'}
 $port = [IO.File]::ReadAllText($portFile)
 & (Join-Path $folder 'WinHttpCancellationTests.exe') "http://127.0.0.1:$port/cancel" $marker
 if($LASTEXITCODE -ne 0){throw 'Native cancellation failed'}
 Receive-Job $job -Wait -AutoRemoveJob
} finally { if(Get-Job -Id $job.Id -ErrorAction SilentlyContinue){ Stop-Job $job; Remove-Job $job }; Pop-Location }

