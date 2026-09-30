#!/usr/bin/env bash
# Build the pinned NetBird bridge with the same tracked proxy overlay as Windows.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
project_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project_root"
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]]
if [[ ! -d artifacts/netbird-proxy-source ]]; then
  python3 scripts/prepare-netbird-proxy.py
fi
# Refresh only our overlay; never modify the module cache or upstream sources.
cp native/netbird/proxy-overlay/*.go artifacts/netbird-proxy-source/util/letsassistproxy/
out="$project_root/artifacts/macos-arm64/bin"
mkdir -p "$out"
cd native/netbird
# Put the target in cgo's tracked flags as well as the compiler environment, so
# a cached object from a different deployment target cannot be reused.
export CGO_CFLAGS="${CGO_CFLAGS:-} -arch arm64 -mmacosx-version-min=$MACOSX_DEPLOYMENT_TARGET"
export CGO_CXXFLAGS="${CGO_CXXFLAGS:-} -arch arm64 -mmacosx-version-min=$MACOSX_DEPLOYMENT_TARGET"
export CGO_LDFLAGS="${CGO_LDFLAGS:-} -arch arm64 -mmacosx-version-min=$MACOSX_DEPLOYMENT_TARGET"
GOOS=darwin GOARCH=arm64 CGO_ENABLED=1 go build -buildmode=c-shared -o "$out/libLetsAssistNetBird.new.dylib" .
install_name_tool -id @rpath/libLetsAssistNetBird.dylib "$out/libLetsAssistNetBird.new.dylib"
codesign --force --sign - "$out/libLetsAssistNetBird.new.dylib"
mv "$out/libLetsAssistNetBird.new.dylib" "$out/libLetsAssistNetBird.dylib"
mv "$out/libLetsAssistNetBird.new.h" "$out/libLetsAssistNetBird.h"
