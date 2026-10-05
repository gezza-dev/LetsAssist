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
 for name in MacCaptureSurfaceEncoderTests MacVideoToolboxOutputTests;do
  clang "${common[@]}" -I"$LETSASSIST_MACOS_ARTIFACTS/ffmpeg-7.1.1" "tests/$name.c" \
   "$LETSASSIST_MACOS_ARTIFACTS/libyuv/libyuv.a" -L"$runtime" -lavcodec.61 -lavutil.59 -lswscale.8 -lc++ \
   -framework CoreVideo -framework VideoToolbox -framework CoreFoundation -Wl,-rpath,"$runtime" -o "$out/tests/$name"
 done
 for fps in 30 60;do
  "$out/tests/MacCaptureSurfaceEncoderTests" "$fps" > "$out/surface-$fps-tests.log" 2>&1
  printf 'PASS Surface H.264/HEVC %s FPS, live 6/8/2 Mbps, colors, five reconnects per codec\n' "$fps"
 done
 "$out/tests/MacVideoToolboxOutputTests" > "$out/callback-tests.log" 2>&1
 printf 'PASS Callback output ownership, idle update, wake, five reconnects\n'
fi
