#!/usr/bin/env bash
# Build the pinned NetBird bridge with the same tracked proxy overlay as Windows.
set -euo pipefail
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
go build -buildmode=c-shared -o "$out/libLetsAssistNetBird.new.dylib" .
install_name_tool -id @rpath/libLetsAssistNetBird.dylib "$out/libLetsAssistNetBird.new.dylib"
codesign --force --sign - "$out/libLetsAssistNetBird.new.dylib"
mv "$out/libLetsAssistNetBird.new.dylib" "$out/libLetsAssistNetBird.dylib"
mv "$out/libLetsAssistNetBird.new.h" "$out/libLetsAssistNetBird.h"
