param([string]$DependencyDirectory='')
$ErrorActionPreference='Stop'
$taskRoot=Split-Path -Parent $PSScriptRoot
if(-not $DependencyDirectory){$DependencyDirectory=Join-Path $taskRoot 'artifacts/chroma-lab-deps'}
$taskOut=Join-Path $taskRoot 'artifacts/LetsAssist-Chroma-Lab-v1'
$taskVendor=Join-Path $DependencyDirectory 'ffmpeg-9.0.2-essentials_build'
foreach($taskRequired in @("$taskVendor/bin/ffmpeg.exe","$taskVendor/bin/ffprobe.exe","$DependencyDirectory/python-embed.zip","$DependencyDirectory/ffmpeg.7z","$DependencyDirectory/ffmpeg-7z.sha256")){
 if(-not (Test-Path -LiteralPath $taskRequired)){throw "Missing dependency: $taskRequired"}
}
$taskHash=(Get-Content "$DependencyDirectory/ffmpeg-7z.sha256" -Raw).Trim().Split(' ')[0]
if((Get-FileHash "$DependencyDirectory/ffmpeg.7z").Hash -ne $taskHash){throw 'FFmpeg archive checksum mismatch'}
New-Item -ItemType Directory -Force $taskOut,"$taskOut/bin","$taskOut/python","$taskOut/licenses" | Out-Null
Copy-Item "$taskRoot/tools/chroma-lab/*" $taskOut
Copy-Item "$taskVendor/bin/ffmpeg.exe","$taskVendor/bin/ffprobe.exe" "$taskOut/bin"
Copy-Item "$taskVendor/LICENSE","$taskVendor/README.txt" "$taskOut/licenses"
Expand-Archive -LiteralPath "$DependencyDirectory/python-embed.zip" -DestinationPath "$taskOut/python" -Force
Copy-Item "$taskOut/python/LICENSE.txt" "$taskOut/licenses/Python-LICENSE.txt"
$taskNotes=@(
 'Local diagnostic only; separate from production LetsAssist runtime.'
 'FFmpeg 9.0.2 essentials, GPLv3, libx264 enabled.'
 'Windows supplier linked from https://ffmpeg.org/download.html'
 'https://github.com/GyanD/codexffmpeg/releases/download/9.0.2/ffmpeg-9.0.2-essentials_build.7z'
 "FFmpeg archive SHA256: $taskHash"
 'Build/source provenance: https://www.gyan.dev/ffmpeg/builds/ and licenses/README.txt'
 'Python 3.12.10 Windows embeddable AMD64:'
 'https://www.python.org/ftp/python/3.12.10/python-3.12.10-embed-amd64.zip'
 ('Python archive SHA256: '+(Get-FileHash "$DependencyDirectory/python-embed.zip").Hash)
 'Rebuild: stage those archives under artifacts/chroma-lab-deps, verify FFmpeg published checksum, extract its archive, run scripts/package-chroma-lab.ps1.'
 'Do not replace production DLLs with this diagnostic build. No application version changes.'
)
$taskNotes | Set-Content -Encoding UTF8 "$taskOut/DEPENDENCIES.txt"
$taskFiles=Get-ChildItem $taskOut -Recurse -File | Where-Object { $_.FullName -notlike "$taskOut\Reports\*" -and $_.Name -ne 'manifest.json' }
$taskManifest=@($taskFiles | ForEach-Object {@{path=$_.FullName.Substring($taskOut.Length+1).Replace('\','/');sha256=(Get-FileHash -LiteralPath $_.FullName).Hash}})
$taskManifest | ConvertTo-Json -Depth 4 | Set-Content -Encoding UTF8 "$taskOut/manifest.json"
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$taskZipPath=Join-Path $taskRoot 'artifacts/LetsAssist-Chroma-Lab-v1.zip'
# Recreate only this package; reports are never included.
$taskStream=[IO.File]::Open($taskZipPath,[IO.FileMode]::Create)
$taskZip=[IO.Compression.ZipArchive]::new($taskStream,[IO.Compression.ZipArchiveMode]::Create)
try{
 foreach($taskEntry in $taskManifest){[IO.Compression.ZipFileExtensions]::CreateEntryFromFile($taskZip,(Join-Path $taskOut $taskEntry.path),('LetsAssist-Chroma-Lab-v1/'+$taskEntry.path)) | Out-Null}
 [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($taskZip,"$taskOut/manifest.json",'LetsAssist-Chroma-Lab-v1/manifest.json') | Out-Null
}finally{$taskZip.Dispose();$taskStream.Dispose()}
Write-Host "Package: $taskZipPath"
