#!/usr/bin/env bash
# Synthetic source only; never requests TCC or starts physical capture.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
cd "$(dirname "$0")/.."
out="$LETSASSIST_MACOS_ARTIFACTS/capture-diagnostic-tests"
mkdir -p "$out/units"
common=(-arch "$LETSASSIST_MACOS_ARCH" -mmacosx-version-min=12.3 -O2 -fobjc-arc -fblocks -Wall -Wextra -Werror)
frameworks=(-framework ScreenCaptureKit -framework ApplicationServices -framework AppKit -framework Foundation
 -framework CoreMedia -framework CoreVideo -framework CoreImage -framework IOSurface)
clang "${common[@]}" -DLETSASSIST_CAPTURE_SURFACE_FIXTURE tests/MacCaptureSurfaceNativeTests.m \
 "${frameworks[@]}" -o "$out/NativeTests"
"$out/NativeTests" > "$out/native.log" 2>&1
for variant in present absent;do
 extra=();[[ "$variant" != absent ]] || extra=(-DLETSASSIST_DIAGNOSTIC_ABSENT)
 clang "${common[@]}" ${extra[@]+"${extra[@]}"} -dynamiclib tests/MacCaptureDiagnosticsFixture.m \
  "${frameworks[@]}" -o "$out/libfixture-$variant.dylib"
done
fpc -B -P"$LETSASSIST_MACOS_CPU" -Tdarwin -WM12.3 \
 -k-no_fixup_chains -k-no_objc_relative_method_lists \
 -Fusrc/common -Fusrc/capture -Fusrc/input -Fusrc/video -Fusrc/platform/macos \
 -FU"$out/units" -o"$out/PascalTests" tests/MacCaptureDiagnosticsTests.lpr > "$out/build.log" 2>&1
for variant in present absent;do
 "$out/PascalTests" "$out/libfixture-$variant.dylib" "$variant" > "$out/pascal-$variant.log" 2>&1
done
printf 'PASS native/Pascal capture diagnostics and optional legacy runtime (%s)\n' "$LETSASSIST_MACOS_ARCH"
