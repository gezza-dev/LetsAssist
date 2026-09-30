#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
project_root="$(cd "$(dirname "$0")/.." && pwd)"
out="$project_root/artifacts/macos-arm64/http-runtime"
mkdir -p "$out"
clang -dynamiclib -arch arm64 -fobjc-arc -O2 -Wall -Wextra -Werror \
  -framework Foundation -framework Network -install_name @rpath/libletsassist_http.dylib \
  "$project_root/native/macos/letsassist_http.m" -o "$out/libletsassist_http.dylib"
codesign --force --sign - "$out/libletsassist_http.dylib"
