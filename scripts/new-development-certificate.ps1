[CmdletBinding()]
param(
    [ValidateRange(1, 365)]
    [int]$ValidDays = 30
)

$ErrorActionPreference = 'Stop'
$dnsNames = @('localhost', $env:COMPUTERNAME) | Select-Object -Unique
$certificate = New-SelfSignedCertificate `
    -Subject "CN=$env:COMPUTERNAME" `
    -DnsName $dnsNames `
    -CertStoreLocation 'Cert:\CurrentUser\My' `
    -KeyAlgorithm RSA `
    -KeyLength 2048 `
    -KeyUsage DigitalSignature `
    -HashAlgorithm SHA256 `
    -NotAfter (Get-Date).AddDays($ValidDays) `
    -FriendlyName 'LetsAssist 0.3.109 diagnostic certificate'

$sha256 = [System.Security.Cryptography.SHA256]::Create()
try {
    $certificateSha256 = ($sha256.ComputeHash($certificate.RawData) |
        ForEach-Object { $_.ToString('X2') }) -join ''
}
finally {
    $sha256.Dispose()
}

Write-Host 'Development certificate created in Cert:\CurrentUser\My'
Write-Host "Listener SHA-1 thumbprint: $($certificate.Thumbprint)"
Write-Host "Client expected SHA-256:   $certificateSha256"
Write-Host "Expires: $($certificate.NotAfter.ToString('u'))"
