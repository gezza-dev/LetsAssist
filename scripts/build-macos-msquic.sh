#!/usr/bin/env bash
# Darwin-only EPIPE adaptation, built separately from the pinned upstream tree.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]]
source="$(python3 "$root/scripts/prepare-macos-msquic.py")"
build="$root/artifacts/macos-arm64/msquic-macos-build"
cmake -S "$source" -B "$build" -G Ninja \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DQUIC_BUILD_TEST=OFF -DQUIC_BUILD_PERF=OFF -DQUIC_BUILD_TOOLS=OFF \
  -DQUIC_ENABLE_LOGGING=OFF -DQUIC_EMBED_GIT_HASH=OFF -DQUIC_TLS_LIB=quictls
cmake --build "$build" --parallel 6
file "$build/bin/Release/libmsquic.dylib"
