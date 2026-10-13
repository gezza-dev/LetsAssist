#!/usr/bin/env bash
# Production code paths; synthetic/loopback fixtures only.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
cd "$(dirname "$0")/.."
out="$LETSASSIST_MACOS_ARTIFACTS/universal-tests"
mkdir -p "$out/units" "$out/tests"
cp "$LETSASSIST_MACOS_ARTIFACTS/bin/libletsassist_crypto.dylib" "$out/tests/letsassist_crypto.dll"
flags=(-B -gl -P"$LETSASSIST_MACOS_CPU" -Tdarwin -WM12.3 -k-no_fixup_chains -k-no_objc_relative_method_lists
 -Fusrc/common -Fusrc/capture -Fusrc/video -Fusrc/platform/macos -Fusrc/platform/windows
 -Fusrc/session -Fusrc/security -Fusrc/transport -Fusrc/protocol -Fusrc/input -FU"$out/units")
for name in EventTimingTests ScreenResolutionTests ScreenCaptureResolutionTests ScreenVideoProfileTests CaptureNotificationTests CaptureOutputSizeTests CaptureWorkerTests VideoEncodingTests VideoEncoderDropStatisticsTests VideoEncoderOutputNotificationTests VideoSenderAdaptationTests VideoSenderPressureTests VideoTransportPressureTests AsyncVideoDecoderTests VideoProtocolTests ProtocolTests SessionCodecSelectionTests CodecFallbackChainTests SessionTests MacDecodedFrameOwnershipTests; do
 fpc "${flags[@]}" -o"$out/tests/$name" "tests/$name.lpr" > "$out/$name-build.log" 2>&1
 "$out/tests/$name" > "$out/$name-tests.log" 2>&1
 printf 'PASS %s\n' "$name"
done
"$out/tests/CaptureNotificationTests" 60 > "$out/capture60-tests.log" 2>&1
