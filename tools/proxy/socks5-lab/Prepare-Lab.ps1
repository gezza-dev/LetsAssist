$ErrorActionPreference='Stop'
$credentialPath=Join-Path $PSScriptRoot 'proxy.env'
if(Test-Path -LiteralPath $credentialPath){throw 'proxy.env already exists. Existing credentials have not been changed.'}
$randomBytes=New-Object byte[] 24
$rng=[Security.Cryptography.RandomNumberGenerator]::Create()
try {$rng.GetBytes($randomBytes)} finally {$rng.Dispose()}
$password=[Convert]::ToBase64String($randomBytes).Replace('+','-').Replace('/','_')
$content="PROXY_USER=letsassist-lab`nPROXY_PASSWORD=$password`n"
$stream=[IO.File]::Open($credentialPath,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
try {$bytes=[Text.Encoding]::ASCII.GetBytes($content);$stream.Write($bytes,0,$bytes.Length)} finally {$stream.Dispose()}
Write-Host 'Created proxy.env. Copy it and compose.yaml to the NAS project folder.'
Write-Host 'Username: letsassist-lab'
Write-Host "Password: $password"
Write-Host 'Save this disposable lab password. proxy.env contains it in plaintext; do not share this file with logs.'
