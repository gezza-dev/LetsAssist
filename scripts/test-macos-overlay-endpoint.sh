#!/usr/bin/env bash
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project_root"
out="$project_root/artifacts/macos-arm64"
mkdir -p "$out/units/overlay-endpoint" "$out/bin" "$out/logs"
"${FPC:-/usr/local/bin/fpc}" -B -gl -Fusrc/platform/macos -Fusrc/platform/netbird \
  -Fusrc/session -Fusrc/common -Fusrc/protocol -Fusrc/security \
  -FU"$out/units/overlay-endpoint" -o"$out/bin/MacOverlayEndpointTests" \
  tests/MacOverlayEndpointTests.lpr > "$out/logs/overlay-endpoint-build.log" 2>&1
"$out/bin/MacOverlayEndpointTests"
