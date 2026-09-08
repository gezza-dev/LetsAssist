[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$output = Join-Path $root 'artifacts/hevc-diagnostics'
$units = Join-Path $root 'artifacts/units/hevc-probe'
New-Item -ItemType Directory -Force $output,$units,(Join-Path $output 'Fixtures') | Out-Null
& 'C:/lazarus/fpc/3.2.2/bin/x86_64-win64/fpc.exe' -B -Mobjfpc -Sh "-Fu$root/src/platform/windows" "-FU$units" "-FE$output" "$root/tools/hevc/HevcProbe.lpr"
if ($LASTEXITCODE -ne 0) { throw 'HEVC probe build failed.' }
$controlUnits = Join-Path $root 'artifacts/units/hevc-h264-control'
New-Item -ItemType Directory -Force $controlUnits | Out-Null
& 'C:/lazarus/fpc/3.2.2/bin/x86_64-win64/fpc.exe' -B -Mobjfpc -Sh -dHEVC_PROBE_H264_SELFTEST "-Fu$root/src/platform/windows" "-FU$controlUnits" "-FE$output" '-oH264ControlProbe.exe' "$root/tools/hevc/HevcProbe.lpr"
if ($LASTEXITCODE -ne 0) { throw 'H264 control probe build failed.' }
Copy-Item "$root/tools/hevc/Run-HEVC-Diagnostics.ps1","$root/tools/hevc/Run-HEVC-Diagnostics.cmd" -Destination $output
Copy-Item "$root/tools/hevc/README.txt" -Destination $output
Copy-Item "$root/tools/hevc/Fixtures/*.hevcprobe" -Destination (Join-Path $output 'Fixtures')
Write-Host "Standalone HEVC diagnostics built in $output"
