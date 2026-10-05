#!/usr/bin/env bash
# Darwin-only EPIPE adaptation, built separately from the pinned upstream tree.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
root="$(cd "$(dirname "$0")/.." && pwd)"
source="$(python3 "$root/scripts/prepare-macos-msquic.py")"
build="$LETSASSIST_MACOS_ARTIFACTS/msquic-macos-build"
cmake -S "$source" -B "$build" -G Ninja \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES="$LETSASSIST_MACOS_ARCH" \
  -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOSX_DEPLOYMENT_TARGET" \
  -DCMAKE_OSX_SYSROOT="$(xcrun --show-sdk-path)" \
  -DQUIC_BUILD_TEST=OFF -DQUIC_BUILD_PERF=OFF -DQUIC_BUILD_TOOLS=OFF \
  -DQUIC_ENABLE_LOGGING=OFF -DQUIC_EMBED_GIT_HASH=OFF -DQUIC_TLS_LIB=quictls
cmake --build "$build" --parallel 6
file "$build/bin/Release/libmsquic.dylib"
