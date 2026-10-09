#!/usr/bin/env bash
# Synthetic session/capture fixtures and read-only native display enumeration.
# Never changes the physical display resolution or production settings.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
cd "$(dirname "$0")/.."
out="$LETSASSIST_MACOS_ARTIFACTS/screen-resolution-tests"
runtime="${LETSASSIST_SCREEN_RESOLUTION_RUNTIME:-$HOME/Developer/Builds/LetsAssist/Universal/LetsAssist.app/Contents/Frameworks}"
mkdir -p "$out/tests" "$out/units" "$out/gui-units"
cp "$runtime/libletsassist_crypto.dylib" "$out/tests/letsassist_crypto.dll"
flags=(-B -gl -P"$LETSASSIST_MACOS_CPU" -Tdarwin -WM12.3
  -k-no_fixup_chains -k-no_objc_relative_method_lists
  -Fusrc/common -Fusrc/capture -Fusrc/video -Fusrc/input -Fusrc/session
  -Fusrc/security -Fusrc/transport -Fusrc/protocol
  -Fusrc/platform/macos -Fusrc/platform/windows -FU"$out/units")
for name in ScreenResolutionTests ScreenCaptureResolutionTests VideoSenderAdaptationTests VideoSenderPressureTests VideoReceiverControlTests AsyncVideoDecoderTests VideoEncodingTests SessionTests; do
  "${FPC:-fpc}" "${flags[@]}" -o"$out/tests/$name" "tests/$name.lpr" > "$out/$name-build.log" 2>&1
  "$out/tests/$name" > "$out/$name-tests.log" 2>&1
  printf 'PASS %s (%s)\n' "$name" "$LETSASSIST_MACOS_ARCH"
done
"${LAZBUILD:-lazbuild}" --ws=cocoa --cpu="$LETSASSIST_MACOS_CPU" --os=darwin \
  --opt="-FU$out/gui-units" --opt="-o$out/tests/ScreenResolutionMenuTests" \
  tests/ScreenResolutionMenuTests.lpi > "$out/menu-build.log" 2>&1
"$out/tests/ScreenResolutionMenuTests" > "$out/menu-tests.log" 2>&1
printf 'PASS resolution menu and read-only native catalog (%s)\n' "$LETSASSIST_MACOS_ARCH"

clang -arch "$LETSASSIST_MACOS_ARCH" -mmacosx-version-min=12.3 -O2 -fobjc-arc -Wall -Wextra -Werror \
  tests/MacGpuVideoNativeTests.m -framework AppKit -framework Metal -framework QuartzCore \
  -framework CoreImage -framework CoreVideo -o "$out/tests/MacGpuVideoNativeTests" \
  > "$out/gpu-native-build.log" 2>&1
"$out/tests/MacGpuVideoNativeTests" > "$out/gpu-native-tests.log" 2>&1
printf 'PASS native Metal arrival/completion pacing, diagnostics and reset (%s)\n' "$LETSASSIST_MACOS_ARCH"
