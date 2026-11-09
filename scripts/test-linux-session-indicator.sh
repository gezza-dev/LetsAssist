#!/usr/bin/env bash
# Construct actual Qt controls offscreen; no portal, capture, input or rule changes.
set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/artifacts/linux-$(uname -m)"
lazarus="/usr/lib/lazarus/$(lazbuild --version)"
units="$(fpc -iTP)-$(fpc -iTO)"
mkdir -p "$out/units/session-indicator" "$out/logs"
flags=(-B -gl -Fu"$lazarus/lcl/units/$units/qt5" -Fu"$lazarus/lcl/units/$units" -Fu"$lazarus/components/lazutils/lib/$units" -FU"$out/units/session-indicator" -FE"$out/bin")
for dir in platform/linux common capture input gui protocol video; do flags+=(-Fu"src/$dir"); done
fpc "${flags[@]}" tests/LinuxSessionIndicatorTests.lpr > "$out/logs/LinuxSessionIndicatorTests-build.log" 2>&1
QT_QPA_PLATFORM=offscreen timeout 30 "$out/bin/LinuxSessionIndicatorTests"
