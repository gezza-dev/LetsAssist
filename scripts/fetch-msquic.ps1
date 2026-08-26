[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$lockPath = Join-Path $projectRoot 'dependencies\msquic.lock.json'
$lock = Get-Content -LiteralPath $lockPath -Raw | ConvertFrom-Json
$binaryRoot = Join-Path $projectRoot 'artifacts\bin'
New-Item -ItemType Directory -Force -Path $binaryRoot | Out-Null

function Install-MsQuicPackage {
    param(
        [Parameter(Mandatory)] [string] $PackageName,
        [Parameter(Mandatory)] [string] $ExpectedHash,
        [Parameter(Mandatory)] [string] $DependencyDirectory,
        [Parameter(Mandatory)] [string] $DestinationFileName
    )

    $normalizedPackageName = $PackageName.ToLowerInvariant()
    $packageFileName = "$normalizedPackageName.$($lock.version).nupkg"
    $packageUrl = "https://api.nuget.org/v3-flatcontainer/$normalizedPackageName/" +
        "$($lock.version)/$packageFileName"
    $dependencyRoot = Join-Path $projectRoot "artifacts\deps\$DependencyDirectory"
    $archivePath = Join-Path $dependencyRoot $packageFileName
    $expandedPath = Join-Path $dependencyRoot 'package'

    New-Item -ItemType Directory -Force -Path $dependencyRoot | Out-Null
    if (-not (Test-Path -LiteralPath $archivePath -PathType Leaf)) {
        Invoke-WebRequest -Uri $packageUrl -OutFile $archivePath
    }
    $actualHash = (Get-FileHash -LiteralPath $archivePath -Algorithm SHA256).Hash
    if ($actualHash -ne $ExpectedHash) {
        throw "$PackageName package hash mismatch: $actualHash"
    }
    if (-not (Test-Path -LiteralPath $expandedPath -PathType Container)) {
        $zipPath = Join-Path $dependencyRoot 'package.zip'
        Copy-Item -LiteralPath $archivePath -Destination $zipPath -Force
        Expand-Archive -LiteralPath $zipPath -DestinationPath $expandedPath
    }
    Copy-Item -LiteralPath (Join-Path $expandedPath `
        'build\native\bin\x64\msquic.dll') `
        -Destination (Join-Path $binaryRoot $DestinationFileName) -Force
}

Install-MsQuicPackage `
    -PackageName $lock.windowsSchannelNuGetPackage `
    -ExpectedHash $lock.windowsSchannelNuGetSha256 `
    -DependencyDirectory "msquic-$($lock.version)" `
    -DestinationFileName 'msquic.dll'
Install-MsQuicPackage `
    -PackageName $lock.windowsOpenSslNuGetPackage `
    -ExpectedHash $lock.windowsOpenSslNuGetSha256 `
    -DependencyDirectory "msquic-openssl-$($lock.version)" `
    -DestinationFileName 'msquic-openssl.dll'

Write-Host "MsQuic $($lock.version) Schannel and OpenSSL verified and staged in $binaryRoot"
