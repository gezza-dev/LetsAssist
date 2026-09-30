#!/usr/bin/env bash
# Build an isolated UDP diagnostic MsQuic with the same Darwin fix as the normal build.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
root="$(cd "$(dirname "$0")/.." && pwd)"
out="$root/artifacts/macos-arm64"
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]]
diagnostic_source="$(python3 "$root/scripts/prepare-macos-msquic.py" --diagnostics)"
cmake -S "$diagnostic_source" -B "$out/msquic-diagnostic-build" -G Ninja \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOSX_DEPLOYMENT_TARGET" \
  -DCMAKE_OSX_SYSROOT="$(xcrun --show-sdk-path)" \
  -DQUIC_BUILD_TEST=OFF -DQUIC_BUILD_PERF=OFF -DQUIC_BUILD_TOOLS=OFF \
  -DQUIC_ENABLE_LOGGING=OFF -DQUIC_EMBED_GIT_HASH=OFF -DQUIC_TLS_LIB=quictls
cmake --build "$out/msquic-diagnostic-build" --parallel 6
file "$out/msquic-diagnostic-build/bin/Release/libmsquic.dylib"
