$ErrorActionPreference='Stop'
$projectRoot=Split-Path -Parent $PSScriptRoot
$source=Join-Path $projectRoot 'tools/proxy/wpad-lab'
$output=Join-Path $projectRoot 'artifacts/LetsAssist-WPAD-Local-Lab'
New-Item -ItemType Directory -Force -Path $output,(Join-Path $output 'sources') | Out-Null
Push-Location $source
try {
 & go test -race -timeout 30s .
 if($LASTEXITCODE -ne 0){throw 'Local WPAD server tests failed'}
 & go build -trimpath -ldflags '-s -w' -o (Join-Path $output 'LetsAssist-WPAD-Lab.exe') .
 if($LASTEXITCODE -ne 0){throw 'Local WPAD helper build failed'}
}finally{Pop-Location}
Copy-Item -LiteralPath (Join-Path $source 'WPAD-Lab.ps1'),(Join-Path $source 'LEGGIMI.txt') -Destination $output
Copy-Item -LiteralPath (Join-Path $source 'go.mod'),(Join-Path $source 'main.go'),(Join-Path $source 'main_test.go') -Destination (Join-Path $output 'sources')
$goRoot=& go env GOROOT
Copy-Item -LiteralPath (Join-Path $goRoot 'LICENSE') -Destination (Join-Path $output 'Go-LICENSE.txt')
Copy-Item -LiteralPath (Join-Path $projectRoot 'LICENSE') -Destination (Join-Path $output 'LetsAssist-LICENSE.txt')
$tokens=$null;$errors=$null
[void][Management.Automation.Language.Parser]::ParseFile((Join-Path $output 'WPAD-Lab.ps1'),[ref]$tokens,[ref]$errors)
if($errors.Count){throw ($errors|Out-String)}
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $output 'WPAD-Lab.ps1') -Mode Plan
if($LASTEXITCODE -ne 0){throw 'Windows PowerShell 5.1 Plan failed'}
$files=@('LetsAssist-WPAD-Lab.exe','WPAD-Lab.ps1','LEGGIMI.txt','Go-LICENSE.txt','LetsAssist-LICENSE.txt','sources/go.mod','sources/main.go','sources/main_test.go')
$files|ForEach-Object{[ordered]@{name=$_;sha256=(Get-FileHash -LiteralPath (Join-Path $output $_)).Hash}}|ConvertTo-Json|Set-Content (Join-Path $output 'manifest.json') -Encoding UTF8
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zipStream=[IO.File]::Open(($output+'.zip'),[IO.FileMode]::Create)
$archive=[IO.Compression.ZipArchive]::new($zipStream,[IO.Compression.ZipArchiveMode]::Create)
try{foreach($file in ($files+@('manifest.json'))){[void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive,(Join-Path $output $file),$file)}}finally{$archive.Dispose();$zipStream.Dispose()}
Write-Host ('Local WPAD lab package: '+$output+'.zip')
