#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=artifacts/macos-arm64
mkdir -p "$out/bin" "$out/units/indicator" "$out/logs"
clang -arch arm64 -fobjc-arc -fblocks -Wall -Wextra -Werror -DLETSASSIST_INDICATOR_TEST \
  native/macos/letsassist_indicator.m -framework AppKit -framework ApplicationServices \
  -o "$out/bin/MacIndicatorNativeTests"
"$out/bin/MacIndicatorNativeTests" > "$out/logs/indicator-native-tests.log" 2>&1
cat "$out/logs/indicator-native-tests.log"
"${FPC:-/usr/local/bin/fpc}" -Fusrc/common -FU"$out/units/indicator" \
  -o"$out/bin/SessionIndicatorPolicyTests" tests/SessionIndicatorPolicyTests.lpr \
  > "$out/logs/indicator-policy-build.log" 2>&1
"$out/bin/SessionIndicatorPolicyTests" > "$out/logs/indicator-policy-tests.log" 2>&1
cat "$out/logs/indicator-policy-tests.log"
# Build the optional real-capture fixture, but do not request TCC permission or
# launch it as an unsigned executable. The caller must use an already authorized
# signed app identity. It records only checks against its synthetic green window.
clang -arch arm64 -fobjc-arc -fblocks -Wall -Wextra -Werror \
  tests/MacIndicatorCaptureTests.m native/macos/letsassist_capture.m \
  -framework AppKit -framework ScreenCaptureKit -framework ApplicationServices \
  -framework CoreVideo -framework CoreMedia -o "$out/bin/MacIndicatorCaptureTests"
echo 'Real capture fixture compiled; running it with existing screen consent is a separate check.'
scripts/build-macos-capture.sh > "$out/logs/indicator-native-build.log" 2>&1
"${LAZBUILD:-$(command -v lazbuild)}" --ws=cocoa --cpu=aarch64 --os=darwin \
  tests/MacSessionIndicatorTests.lpi > "$out/logs/indicator-bridge-build.log" 2>&1
"$out/bin/MacSessionIndicatorTests" "$PWD/$out/capture-runtime/libletsassist_capture.dylib" \
  > "$out/logs/indicator-bridge-tests.log" 2>&1
cat "$out/logs/indicator-bridge-tests.log"
