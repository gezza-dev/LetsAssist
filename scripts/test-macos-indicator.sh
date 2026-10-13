#!/usr/bin/env bash
set -euo pipefail
export LETSASSIST_MACOS_ARCH="${LETSASSIST_MACOS_ARCH:-$(uname -m)}"
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
cd "$(dirname "$0")/.."
out="$LETSASSIST_MACOS_ARTIFACTS/indicator-tests"
mkdir -p "$out/bin" "$out/units/indicator" "$out/logs"
clang -Wall -Wextra -Werror tests/BannerInputNativeTests.c -o "$out/bin/BannerInputNativeTests"
"$out/bin/BannerInputNativeTests"
clang -arch "$LETSASSIST_MACOS_ARCH" -fobjc-arc -fblocks -Wall -Wextra -Werror -DLETSASSIST_INDICATOR_TEST \
  native/macos/letsassist_indicator.m -framework AppKit -framework ApplicationServices \
  -o "$out/bin/MacIndicatorNativeTests"
"$out/bin/MacIndicatorNativeTests" > "$out/logs/indicator-native-tests.log" 2>&1
cat "$out/logs/indicator-native-tests.log"
"${FPC:-/usr/local/bin/fpc}" -P"$LETSASSIST_MACOS_CPU" -Tdarwin -WM12.3 -Fusrc/common -FU"$out/units/indicator" \
  -o"$out/bin/SessionIndicatorPolicyTests" tests/SessionIndicatorPolicyTests.lpr \
  > "$out/logs/indicator-policy-build.log" 2>&1
"$out/bin/SessionIndicatorPolicyTests" > "$out/logs/indicator-policy-tests.log" 2>&1
cat "$out/logs/indicator-policy-tests.log"
# Build the optional real-capture fixture, but do not request TCC permission or
# launch it as an unsigned executable. The caller must use an already authorized
# signed app identity. It records only checks against its synthetic green window.
clang -arch "$LETSASSIST_MACOS_ARCH" -fobjc-arc -fblocks -Wall -Wextra -Werror \
  tests/MacIndicatorCaptureTests.m native/macos/letsassist_capture.m \
  -framework AppKit -framework ScreenCaptureKit -framework ApplicationServices \
  -framework CoreVideo -framework CoreMedia -o "$out/bin/MacIndicatorCaptureTests"
echo 'Real capture fixture compiled; running it with existing screen consent is a separate check.'
scripts/build-macos-capture.sh > "$out/logs/indicator-native-build.log" 2>&1
"${LAZBUILD:-$(command -v lazbuild)}" --ws=cocoa --cpu="$LETSASSIST_MACOS_CPU" --os=darwin \
  --opt=-WM12.3 --opt=-k-no_fixup_chains --opt=-k-no_objc_relative_method_lists \
  --opt="-FU$out/units/indicator" --opt="-o$out/bin/MacSessionIndicatorTests" \
  tests/MacSessionIndicatorTests.lpi > "$out/logs/indicator-bridge-build.log" 2>&1
"$out/bin/MacSessionIndicatorTests" "$LETSASSIST_MACOS_ARTIFACTS/capture-runtime/libletsassist_capture.dylib" \
  > "$out/logs/indicator-bridge-tests.log" 2>&1
cat "$out/logs/indicator-bridge-tests.log"
