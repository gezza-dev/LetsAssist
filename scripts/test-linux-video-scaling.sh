#!/usr/bin/env bash
# Synthetic Qt bitmap/viewer tests; no desktop capture, portal or remote input.
set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/artifacts/linux-$(uname -m)"
lazarus="/usr/lib/lazarus/$(lazbuild --version)"
units="$(fpc -iTP)-$(fpc -iTO)"
mkdir -p "$out/units/video-scaling" "$out/logs"
flags=(-B -gl -Fu"$lazarus/lcl/units/$units/qt5" -Fu"$lazarus/lcl/units/$units" -Fu"$lazarus/components/lazutils/lib/$units" -FU"$out/units/video-scaling" -FE"$out/bin")
for dir in common gui platform/linux platform/macos platform/netbird capture input protocol security session video transport/msquic; do flags+=(-Fu"src/$dir"); done
for test in LinuxVideoScalingTests LinuxRemoteViewerTests; do
  fpc "${flags[@]}" "tests/$test.lpr" > "$out/logs/$test-build.log" 2>&1
  QT_QPA_PLATFORM=offscreen timeout 45 "$out/bin/$test"
done
