#!/usr/bin/env bash
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
out="$project_root/artifacts/macos-arm64/network-runtime"
mkdir -p "$out"
clang -dynamiclib -arch arm64 -O2 -Wall -Wextra -Werror \
  -framework Security -framework CoreFoundation \
  -install_name @rpath/libletsassist_network.dylib \
  "$project_root/native/macos/letsassist_network.c" -o "$out/libletsassist_network.dylib"
codesign --force --sign - "$out/libletsassist_network.dylib"
