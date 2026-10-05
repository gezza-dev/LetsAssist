#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
project_root="$(cd "$(dirname "$0")/.." && pwd)"
out="$LETSASSIST_MACOS_ARTIFACTS/http-runtime"
mkdir -p "$out"
clang -dynamiclib -arch "$LETSASSIST_MACOS_ARCH" -fobjc-arc -O2 -Wall -Wextra -Werror \
  -framework Foundation -framework Network -install_name @rpath/libletsassist_http.dylib \
  "$project_root/native/macos/letsassist_http.m" -o "$out/libletsassist_http.dylib"
codesign --force --sign - "$out/libletsassist_http.dylib"
