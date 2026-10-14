#!/usr/bin/env bash
# No OS permissions or desktop capture: IOSurface/pixel fixtures only.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
cd "$(dirname "$0")/.."
out="$LETSASSIST_MACOS_ARTIFACTS/universal-tests"
mkdir -p "$out/tests"
runtime="$LETSASSIST_MACOS_ARTIFACTS/video-runtime"
common=(-arch "$LETSASSIST_MACOS_ARCH" -mmacosx-version-min=12.3 -O2 -Wall -Wextra -Werror)
for name in MacCaptureSurfaceNativeTests MacGpuVideoNativeTests;do
 extra=()
 [[ "$name" != MacCaptureSurfaceNativeTests ]] || extra=(-DLETSASSIST_CAPTURE_SURFACE_FIXTURE)
 clang "${common[@]}" ${extra[@]+"${extra[@]}"} -fobjc-arc -fblocks "tests/$name.m" \
  -framework ScreenCaptureKit -framework ApplicationServices -framework AppKit -framework Foundation \
  -framework CoreMedia -framework CoreVideo -framework CoreImage -framework IOSurface -framework Metal -framework QuartzCore \
  -o "$out/tests/$name"
 "$out/tests/$name" > "$out/$name-tests.log" 2>&1
 printf 'PASS %s\n' "$name"
done
if [[ "$LETSASSIST_MACOS_ARCH" == arm64 ]];then
 for name in MacCaptureSurfaceEncoderTests MacVideoToolboxOutputTests MacVideoToolboxStaticQualityTests;do
  clang "${common[@]}" -I"$LETSASSIST_MACOS_ARTIFACTS/ffmpeg-9.0.2" "tests/$name.c" \
   "$LETSASSIST_MACOS_ARTIFACTS/libyuv/libyuv.a" -L"$runtime" -lavcodec.63 -lavutil.61 -lswscale.10 -lc++ \
   -framework CoreVideo -framework VideoToolbox -framework CoreFoundation -Wl,-rpath,"$runtime" -o "$out/tests/$name"
 done
 clang "${common[@]}" -DLETSASSIST_OUTPUT_VALIDATED_FIXTURE \
  -I"$LETSASSIST_MACOS_ARTIFACTS/ffmpeg-9.0.2" tests/MacVideoToolboxOutputTests.c \
  "$LETSASSIST_MACOS_ARTIFACTS/libyuv/libyuv.a" -L"$runtime" -lavcodec.63 -lavutil.61 -lswscale.10 -lc++ \
  -framework CoreVideo -framework VideoToolbox -framework CoreFoundation -Wl,-rpath,"$runtime" \
  -o "$out/tests/MacVideoToolboxOutputValidatedTests"
 for fps in 30 60;do
  "$out/tests/MacCaptureSurfaceEncoderTests" "$fps" > "$out/surface-$fps-tests.log" 2>&1
  printf 'PASS Surface H.264/HEVC %s FPS, live 6/8/2 Mbps, colors, five reconnects per codec\n' "$fps"
 done
 "$out/tests/MacVideoToolboxStaticQualityTests" > "$out/static-quality-tests.log" 2>&1
 "$out/tests/MacVideoToolboxStaticQualityTests" --fps > "$out/static-quality-fps-tests.log" 2>&1
 printf 'PASS synthetic Retina first-picture rate/quality benchmark\n'
 "$out/tests/MacVideoToolboxOutputTests" > "$out/callback-tests.log" 2>&1
 "$out/tests/MacVideoToolboxOutputValidatedTests" validated > "$out/callback-validated-tests.log" 2>&1
 printf 'PASS Callback output ownership, idle update, wake, five reconnects\n'
fi
