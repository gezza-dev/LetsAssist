#!/usr/bin/env bash
# Synthetic pixels only; never changes physical resolution, permissions or settings.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
cd "$(dirname "$0")/.."
out="$LETSASSIST_MACOS_ARTIFACTS/encoder-restart-tests"
runtime="${LETSASSIST_ENCODER_RESTART_RUNTIME:-$HOME/Developer/Builds/LetsAssist/ScreenResolution/LetsAssist.app/Contents/Frameworks}"
mkdir -p "$out/tests" "$out/units"
clang -dynamiclib -arch "$LETSASSIST_MACOS_ARCH" -mmacosx-version-min=12.3 -fobjc-arc -O2 \
  tests/MacCaptureSurfaceFixture.m -framework Foundation -framework CoreVideo \
  -o "$out/tests/libletsassist_surface_fixture.dylib" > "$out/fixture-build.log" 2>&1
fpc -B -gl -P"$LETSASSIST_MACOS_CPU" -Tdarwin -WM12.3 \
  -k-no_fixup_chains -k-no_objc_relative_method_lists \
  -Fusrc/common -Fusrc/capture -Fusrc/video -Fusrc/input -Fusrc/platform/macos \
  -Fusrc/session -Fusrc/security -Fusrc/protocol -Fusrc/transport \
  -FU"$out/units" -o"$out/tests/MacEncoderRestartTests" tests/MacEncoderRestartTests.lpr \
  > "$out/build.log" 2>&1
"$out/tests/MacEncoderRestartTests" "$runtime" "$out/tests/libletsassist_surface_fixture.dylib" \
  > "$out/tests.log" 2> "$out/native.log"
cat "$out/tests.log"
