#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
cd "$(dirname "$0")/.."
out="$LETSASSIST_MACOS_ARTIFACTS/capture-runtime"
mkdir -p "$out"
clang -dynamiclib -arch "$LETSASSIST_MACOS_ARCH" -mmacosx-version-min=12.3 -fobjc-arc -fblocks -O2 -Wall -Wextra -Werror \
  native/macos/letsassist_capture.m native/macos/letsassist_cursor.m native/macos/letsassist_indicator.m native/macos/letsassist_process_metrics.m native/macos/letsassist_wallpaper.m -framework ScreenCaptureKit -framework ApplicationServices \
  -framework AppKit -framework Foundation -framework CoreMedia -framework CoreVideo -framework IOSurface -framework CoreImage \
  -Wl,-install_name,@rpath/libletsassist_capture.dylib -o "$out/libletsassist_capture.dylib"
codesign --force --sign - "$out/libletsassist_capture.dylib"
