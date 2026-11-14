param([string]$OutputPath)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
if(-not $OutputPath){$OutputPath=Join-Path $root 'artifacts/CRYPTO-DEPENDENCIES.txt'}
$metadata=& cargo metadata --manifest-path "$root/native/crypto/Cargo.toml" --locked --format-version 1 --filter-platform x86_64-pc-windows-gnu --offline
if($LASTEXITCODE -ne 0){throw 'Build crypto dependencies before collecting license texts'}
$graph=($metadata -join "`n") | ConvertFrom-Json
$text=[Text.StringBuilder]::new()
$cc0Package=$graph.packages | Where-Object name -eq 'secp256k1'
$cc0=Join-Path (Split-Path $cc0Package.manifest_path) 'LICENSE'
foreach($package in $graph.packages) {
 if(-not $package.source -or $package.id -notin $graph.resolve.nodes.id){continue}
 [void]$text.AppendLine("===== $($package.name) $($package.version): $($package.license) =====")
 $directory=Split-Path $package.manifest_path
 $licenses=@(Get-ChildItem -LiteralPath $directory -File | Where-Object Name -Match '^(LICENSE|COPYING|COPYRIGHT|UNLICENSE)')
 if($package.name -eq 'secp256k1-sys'){$licenses+=Get-Item "$directory/depend/secp256k1/COPYING"}
 # These CC0 crates ship their SPDX declaration but no copy of the standard text.
 if($licenses.Count -eq 0 -and $package.license -eq 'CC0-1.0'){$licenses=@(Get-Item $cc0)}
 if($licenses.Count -eq 0){throw "Missing license text: $($package.name)"}
 foreach($license in $licenses){[void]$text.AppendLine([IO.File]::ReadAllText($license.FullName))}
}
[IO.File]::WriteAllText($OutputPath,$text.ToString())
