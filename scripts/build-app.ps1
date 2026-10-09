[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$lazbuild = 'C:\lazarus\lazbuild.exe'
$fpc = 'C:\lazarus\fpc\3.2.2\bin\x86_64-win64\fpc.exe'
$projectFile = Join-Path $projectRoot 'src\gui\LetsAssist.lpi'
$binaryRoot = Join-Path $projectRoot 'artifacts\bin'
$unitRoot = Join-Path $projectRoot 'artifacts\units'

if (-not (Test-Path -LiteralPath $lazbuild -PathType Leaf)) {
    throw "Lazarus build tool not found: $lazbuild"
}
if (-not (Test-Path -LiteralPath $fpc -PathType Leaf)) {
    throw "Free Pascal compiler not found: $fpc"
}

New-Item -ItemType Directory -Force -Path $binaryRoot, $unitRoot | Out-Null
if (-not (Test-Path -LiteralPath (Join-Path $projectRoot 'src\gui\LetsAssist.ico') -PathType Leaf)) {
    throw 'Approved application icon is missing: src\gui\LetsAssist.ico'
}
$iconManifest = Get-Content -LiteralPath (Join-Path $projectRoot 'src\gui\assets\app-icon\native-icons.json') -Raw | ConvertFrom-Json
# Git may check out the text master with CRLF on Windows; approved hashes use LF.
$masterBytes = [Text.Encoding]::UTF8.GetBytes([IO.File]::ReadAllText((Join-Path $projectRoot 'src\gui\assets\app-icon\letsassist.svg')).Replace("`r`n", "`n"))
$masterHasher = [Security.Cryptography.SHA256]::Create()
try { $masterHash = [BitConverter]::ToString($masterHasher.ComputeHash($masterBytes)).Replace('-', '') }
finally { $masterHasher.Dispose() }
if ($masterHash -ne $iconManifest.source_sha256) {
    throw 'Icon master changed: regenerate the approved native icon assets.'
}
foreach ($entry in $iconManifest.files_sha256.PSObject.Properties) {
    $assetHash = (Get-FileHash -LiteralPath (Join-Path $projectRoot $entry.Name) -Algorithm SHA256).Hash
    if ($assetHash -ne $entry.Value) { throw "Native icon changed: $($entry.Name)" }
}
& $lazbuild '--build-mode=Release' $projectFile
if ($LASTEXITCODE -ne 0) {
    throw 'LetsAssist application build failed.'
}

if (-not (Test-Path -LiteralPath (Join-Path $binaryRoot 'LetsAssist.exe'))) {
    throw 'LetsAssist.exe was not produced.'
}

# Every string the interface shows, extracted into the file translators work
# in. The compiler writes the table as .rsj beside the unit; rstconv turns
# that into the .po. The IDE does this itself when it builds, but a build
# from the command line is the one that has to be relied on, and a .po that
# is only ever refreshed by hand is a .po that goes stale.
$stringTable = Join-Path $projectRoot 'artifacts\units\gui\x86_64-win64\LetsAssistStrings.rsj'
$rstconv = 'C:\lazarus\fpc\3.2.2\bin\x86_64-win64\rstconv.exe'
if ((Test-Path -LiteralPath $stringTable) -and (Test-Path -LiteralPath $rstconv)) {
    $languageRoot = Join-Path $projectRoot 'languages'
    New-Item -ItemType Directory -Force -Path $languageRoot | Out-Null
    & $rstconv -i $stringTable -o (Join-Path $languageRoot 'letsassist.po') -f po
    if ($LASTEXITCODE -ne 0) {
        throw 'The interface strings could not be extracted into languages\letsassist.po.'
    }
    # rstconv writes no header entry, so every msgid is a string somebody reads.
    $stringCount = (Select-String -Path (Join-Path $languageRoot 'letsassist.po') -Pattern '^msgid "' -AllMatches).Count
    Write-Host "Interface strings extracted: $stringCount"
}
else {
    Write-Host 'Interface strings not extracted: rstconv or the string table is missing.'
}
if (-not (Test-Path -LiteralPath (Join-Path $binaryRoot 'msquic.dll'))) {
    throw 'msquic.dll is missing; run scripts\fetch-msquic.ps1 first.'
}
if (-not (Test-Path -LiteralPath (Join-Path $binaryRoot 'msquic-openssl.dll'))) {
    throw 'msquic-openssl.dll is missing; run scripts\fetch-msquic.ps1 first.'
}
if (-not (Test-Path -LiteralPath (Join-Path $binaryRoot 'letsassist_crypto.dll'))) {
    throw 'letsassist_crypto.dll is missing; run scripts\build-crypto.ps1 first.'
}
& $fpc `
    '-B' `
    '-Mobjfpc' `
    '-Sh' `
    '-dLCL' `
    '-dLCLwin32' `
    "-Fu$(Join-Path $projectRoot 'src\gui')" `
    "-Fu$(Join-Path $projectRoot 'src\common')" `
    "-Fu$(Join-Path $projectRoot 'src\capture')" `
    "-Fu$(Join-Path $projectRoot 'src\input')" `
    "-Fu$(Join-Path $projectRoot 'src\platform\windows')" `
    "-Fu$(Join-Path $projectRoot 'src\video')" `
    '-FuC:\lazarus\lcl\units\x86_64-win64\win32' `
    '-FuC:\lazarus\lcl\units\x86_64-win64' `
    '-FuC:\lazarus\components\lazutils\lib\x86_64-win64' `
    '-FuC:\lazarus\packager\units\x86_64-win64' `
    "-FU$unitRoot" `
    "-FE$binaryRoot" `
    (Join-Path $projectRoot 'tests\RemoteSessionFormTests.lpr')
if ($LASTEXITCODE -ne 0) {
    throw 'RemoteSessionFormTests build failed.'
}

& $lazbuild --build-all (Join-Path $projectRoot 'tests\FormLayoutTests.lpi')
if ($LASTEXITCODE -ne 0) { throw 'FormLayoutTests build failed.' }
Write-Host "LetsAssist application built in $binaryRoot"
