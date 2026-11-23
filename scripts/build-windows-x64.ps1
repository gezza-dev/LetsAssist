[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true

$root = Split-Path -Parent $PSScriptRoot
$output = Join-Path $root 'artifacts/windows-x64'
$tools = Join-Path $output 'tools'
$runtime = Join-Path $output 'runtime'
New-Item -ItemType Directory -Force $tools, $runtime | Out-Null

function Get-VerifiedDownload([string] $Url, [string] $Name, [string] $Sha256) {
    $path = Join-Path $tools $Name
    if (-not (Test-Path -LiteralPath $path)) {
        curl.exe --fail --location --retry 3 --silent --show-error $Url --output "$path.partial"
        Move-Item -LiteralPath "$path.partial" -Destination $path -Force
    }
    if ((Get-FileHash -LiteralPath $path).Hash -ne $Sha256) {
        throw "Unexpected SHA-256 for $Name."
    }
    return $path
}

$llvmArchive = Get-VerifiedDownload `
    'https://github.com/mstorsjo/llvm-mingw/releases/download/20261104/llvm-mingw-20261104-ucrt-x86_64.zip' `
    'llvm-mingw.zip' '552191B5754C49A5A20723276A6FC56541EA1922C4C50B7B669022333FC1B40F'
if (-not (Test-Path -LiteralPath (Join-Path $tools 'llvm-mingw-20261104-ucrt-x86_64/bin'))) {
    tar.exe -xf $llvmArchive -C $tools
}
$llvmBin = Join-Path $tools 'llvm-mingw-20261104-ucrt-x86_64/bin'
$env:Path = "$llvmBin;$env:Path"

$rustTarget = 'x86_64-pc-windows-gnullvm'
rustup target add $rustTarget
$env:CARGO_TARGET_X86_64_PC_WINDOWS_GNULLVM_LINKER = 'x86_64-w64-mingw32-clang'
$env:RUSTFLAGS = '-C target-feature=+crt-static'
cargo build --manifest-path "$root/native/crypto/Cargo.toml" --target $rustTarget --target-dir "$output/cargo" --release --locked
$cryptoOut = Join-Path $root 'native/crypto/target/release'
New-Item -ItemType Directory -Force $cryptoOut | Out-Null
Copy-Item -LiteralPath "$output/cargo/$rustTarget/release/libletsassist_crypto.a" -Destination (Join-Path $cryptoOut 'libletsassist_crypto.a') -Force
# Go 1.27.4+ rejects static archives containing LLVM LTO sections in #cgo LDFLAGS.
# Strip .llvmbc/.llvmcmd from .o members only, leaving Windows .dll short-import members intact.
$cryptoArchive = Join-Path $cryptoOut 'libletsassist_crypto.a'
$stripDir = Join-Path $output 'crypto-strip'
if (Test-Path -LiteralPath $stripDir) { Remove-Item -LiteralPath $stripDir -Recurse -Force }
New-Item -ItemType Directory -Force $stripDir | Out-Null
$objMembers = @(& llvm-ar t $cryptoArchive | Where-Object { $_ -like '*.o' })
if ($LASTEXITCODE -ne 0) { throw "llvm-ar t failed on libletsassist_crypto.a" }
if ($objMembers.Count -gt 0) {
    Push-Location $stripDir
    try {
        & llvm-ar x $cryptoArchive @objMembers
        if ($LASTEXITCODE -ne 0) { throw "llvm-ar x failed on libletsassist_crypto.a" }
        foreach ($obj in $objMembers) {
            & llvm-objcopy --remove-section=.llvmbc --remove-section=.llvmcmd $obj
            if ($LASTEXITCODE -ne 0) { throw "llvm-objcopy failed on $obj" }
        }
        & llvm-ar r $cryptoArchive @objMembers
        if ($LASTEXITCODE -ne 0) { throw "llvm-ar r failed on libletsassist_crypto.a" }
    } finally {
        Pop-Location
    }
}
Remove-Item -LiteralPath $stripDir -Recurse -Force

$env:CC = 'x86_64-w64-mingw32-clang'
$env:CXX = 'x86_64-w64-mingw32-clang++'
$env:GOOS = 'windows'
$env:GOARCH = 'amd64'
$env:CGO_ENABLED = '1'
Push-Location $root
try {
    go build -trimpath -ldflags '-H=windowsgui -s -w -extldflags=-static' -o (Join-Path $runtime 'LetsAssist.exe') ./cmd/letsassist
} finally {
    Pop-Location
}

$ffmpeg = Join-Path $output 'ffmpeg'
$runtimeVideo = Join-Path $runtime 'ffmpeg'
New-Item -ItemType Directory -Force $runtimeVideo | Out-Null
Copy-Item -LiteralPath (Join-Path $ffmpeg 'letsassist_capture.dll') -Destination (Join-Path $runtime 'letsassist_capture.dll') -Force
Copy-Item -LiteralPath (Join-Path $ffmpeg 'letsassist_mf.dll') -Destination (Join-Path $runtime 'letsassist_mf.dll') -Force
foreach ($name in @('letsassist_ffmpeg.dll', 'avcodec-63.dll', 'avutil-61.dll')) {
    Copy-Item -LiteralPath (Join-Path $ffmpeg $name) -Destination $runtimeVideo -Force
}
Copy-Item -LiteralPath (Join-Path $ffmpeg 'libvpl.dll'), (Join-Path $ffmpeg 'Intel-oneVPL-LICENSE.txt') -Destination $runtimeVideo -Force
Copy-Item "$root/licenses/tailcat/*.txt" $runtime -Force

$runtimePrefix = ([IO.Path]::GetFullPath($runtime)).TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
$manifest = foreach ($file in Get-ChildItem $runtime -Recurse -File | Where-Object { $_.Extension -in '.exe', '.dll' -or $_.Name -eq 'Intel-oneVPL-LICENSE.txt' }) {
    if ($file.Extension -in '.exe', '.dll') {
        $reader = [IO.BinaryReader]::new($file.OpenRead())
        try {
            if ($reader.ReadUInt16() -ne 0x5a4d) { throw "Invalid executable: $($file.Name)." }
            $reader.BaseStream.Position = 0x3c
            $reader.BaseStream.Position = $reader.ReadUInt32()
            if ($reader.ReadUInt32() -ne 0x4550 -or $reader.ReadUInt16() -ne 0x8664) {
                throw "Expected a native x64 PE: $($file.Name)."
            }
        } finally {
            $reader.Dispose()
        }
    }
    $relativePath = $file.FullName.Substring($runtimePrefix.Length).Replace('\', '/')
    [ordered]@{name = $relativePath; sha256 = (Get-FileHash $file.FullName).Hash}
}
ConvertTo-Json -InputObject @($manifest) | Set-Content (Join-Path $runtime 'package-manifest.json')
