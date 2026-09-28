#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=artifacts/macos-arm64
mkdir -p "$out/units/wallpaper" "$out/bin" "$out/logs"
for name in SessionWallpaperTests SessionTests; do
  "${FPC:-/usr/local/bin/fpc}" -gl -Fusrc/common -Fusrc/capture -Fusrc/video -Fusrc/input \
    -Fusrc/session -Fusrc/security -Fusrc/protocol -Fusrc/transport/msquic -Fusrc/transport \
    -FU"$out/units/wallpaper" -o"$out/bin/$name" "tests/$name.lpr" \
    > "$out/logs/wallpaper-$name-build.log" 2>&1
  "$out/bin/$name" > "$out/logs/wallpaper-$name-tests.log" 2>&1
  cat "$out/logs/wallpaper-$name-tests.log"
done

clang -arch arm64 -fobjc-arc -fblocks -Wall -Wextra -Werror \
  tests/MacWallpaperNativeTests.m -framework AppKit -framework ApplicationServices \
  -framework ScreenCaptureKit -o "$out/bin/MacWallpaperNativeTests"
"$out/bin/MacWallpaperNativeTests" > "$out/logs/wallpaper-native-tests.log" 2>&1
cat "$out/logs/wallpaper-native-tests.log"
scripts/build-macos-capture.sh > "$out/logs/wallpaper-native-build.log" 2>&1
"${LAZBUILD:-$(command -v lazbuild)}" --ws=cocoa --cpu=aarch64 --os=darwin \
  tests/MacWallpaperBridgeTests.lpi > "$out/logs/wallpaper-bridge-build.log" 2>&1
"$out/bin/MacWallpaperBridgeTests" "$PWD/$out/capture-runtime/libletsassist_capture.dylib" \
  > "$out/logs/wallpaper-bridge-tests.log" 2>&1
cat "$out/logs/wallpaper-bridge-tests.log"
# Optional native --capture fixture uses only synthetic windows. Run separately
# in a locally signed bundle with existing consent; never request permission here.
