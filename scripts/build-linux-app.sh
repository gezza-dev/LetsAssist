#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/artifacts/linux-$(uname -m)"
mkdir -p "$out/bin" "$out/logs"

CGO_ENABLED=1 CGO_LDFLAGS="-Wl,-rpath,\$ORIGIN" \
  go build -trimpath -ldflags="-s -w" -o "$out/bin/LetsAssist" ./cmd/letsassist \
  >"$out/logs/linux-app-build.log" 2>&1

bash scripts/prepare-linux-runtime.sh

if [[ ${LETSASSIST_SKIP_DEB:-0} != 1 ]]; then
  python3 scripts/package-linux-deb.py
fi
