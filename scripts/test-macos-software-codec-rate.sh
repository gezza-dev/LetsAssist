#!/usr/bin/env bash
# Production software codecs; synthetic pixels, no user desktop or settings.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
cd "$(dirname "$0")/.."
out="$LETSASSIST_MACOS_ARTIFACTS/software-rate-tests"
mkdir -p "$out/units"
fpc -B -gl -P"$LETSASSIST_MACOS_CPU" -Tdarwin -WM12.3 -k-no_fixup_chains -k-no_objc_relative_method_lists \
 -Fusrc/common -Fusrc/capture -Fusrc/video -Fusrc/platform/macos -FU"$out/units" \
 -o"$out/MacSoftwareCodecBenchmarks" tests/MacSoftwareCodecBenchmarks.lpr > "$out/build.log" 2>&1
"$out/MacSoftwareCodecBenchmarks" "${1:-$LETSASSIST_MACOS_ARTIFACTS/video-runtime/libletsassist_video.dylib}" "${2:-30}" \
 > "$out/rate.csv" 2> "$out/native.log"
cat "$out/rate.csv"
