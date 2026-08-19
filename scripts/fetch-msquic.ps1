[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$lockPath = Join-Path $projectRoot 'dependencies\msquic.lock.json'
$lock = Get-Content -LiteralPath $lockPath -Raw | ConvertFrom-Json
$packageName = $lock.windowsNuGetPackage.ToLowerInvariant()
$packageFileName = "$packageName.$($lock.version).nupkg"
$packageUrl = "https://api.nuget.org/v3-flatcontainer/$packageName/" +
    "$($lock.version)/$packageFileName"
$dependencyRoot = Join-Path $projectRoot "artifacts\deps\msquic-$($lock.version)"
$archivePath = Join-Path $dependencyRoot $packageFileName
$zipPath = Join-Path $dependencyRoot 'package.zip'
$expandedPath = Join-Path $dependencyRoot 'package'

New-Item -ItemType Directory -Force -Path $dependencyRoot | Out-Null
if (-not (Test-Path -LiteralPath $archivePath -PathType Leaf)) {
    Invoke-WebRequest -Uri $packageUrl -OutFile $archivePath
}

$actualHash = (Get-FileHash -LiteralPath $archivePath -Algorithm SHA256).Hash
if ($actualHash -ne $lock.windowsNuGetSha256) {
    throw "MsQuic package hash mismatch: $actualHash"
}

if (-not (Test-Path -LiteralPath $expandedPath -PathType Container)) {
    Copy-Item -LiteralPath $archivePath -Destination $zipPath -Force
    Expand-Archive -LiteralPath $zipPath -DestinationPath $expandedPath
}

$sourceDll = Join-Path $expandedPath 'build\native\bin\x64\msquic.dll'
$binaryRoot = Join-Path $projectRoot 'artifacts\bin'
New-Item -ItemType Directory -Force -Path $binaryRoot | Out-Null
Copy-Item -LiteralPath $sourceDll `
    -Destination (Join-Path $binaryRoot 'msquic.dll') -Force
Write-Host "MsQuic $($lock.version) verified and staged in $binaryRoot"
