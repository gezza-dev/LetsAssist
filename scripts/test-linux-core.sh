#!/usr/bin/env bash
# Shared production units, existing synthetic tests; no desktop capture or input.
set -euo pipefail
[[ $(uname -s) == Linux ]] || { echo 'Linux required' >&2; exit 1; }
cd "$(dirname "$0")/.."
out="$PWD/artifacts/linux-$(uname -m)"
mkdir -p "$out/bin" "$out/logs" "$out/units"
flags=(-B -gl -FE"$out/bin")
for dir in common capture video session security protocol input transport transport/msquic gui platform/netbird platform/linux; do
  flags+=(-Fu"src/$dir")
done
tests=(ProtocolTests CryptoPascalTests SessionTests SessionLifecycleTests InternetSessionPolicyTests
  HeartbeatTests EndpointTests RecentTargetsTests ListeningPortTests
  SessionClipboardTests SessionCodecSelectionTests CodecFallbackChainTests
  SessionVideoQualityTests EventTimingTests ScreenResolutionTests
  ScreenCaptureResolutionTests ScreenVideoProfileTests CaptureNotificationTests
  CaptureOutputSizeTests CaptureWorkerTests VideoEncodingTests
  VideoEncoderDropStatisticsTests VideoEncoderOutputNotificationTests
  VideoSenderAdaptationTests VideoSenderPressureTests VideoTransportPressureTests
  AsyncVideoDecoderTests VideoProtocolTests VideoReceiverControlTests
  SessionIndicatorPolicyTests LinuxDesktopEnvironmentTests LinuxSettingsStoreTests LogPathsTests)
if (( $# )); then tests=("$@"); fi
failed=0
for name in "${tests[@]}"; do
  [[ $name =~ ^[A-Za-z][A-Za-z0-9]*Tests$ && -f tests/$name.lpr ]] || exit 2
  mkdir -p "$out/units/$name"
  if ! "${FPC:-fpc}" "${flags[@]}" -FU"$out/units/$name" "tests/$name.lpr" >"$out/logs/$name-build.log" 2>&1; then
    printf 'BUILD FAIL %s (%s)\n' "$name" "$out/logs/$name-build.log"
    failed=$((failed+1)); continue
  fi
  limit=90
  # This suite includes fourteen independent rendezvous/cleanup scenarios.
  [[ $name != InternetSessionPolicyTests ]] || limit=300
  if timeout "$limit" "$out/bin/$name" >"$out/logs/$name-test.log" 2>&1; then
    printf 'PASS %s\n' "$name"
  else
    printf 'TEST FAIL %s (%s)\n' "$name" "$out/logs/$name-test.log"
    failed=$((failed+1))
  fi
done
printf '%s tests, %s failures\n' "${#tests[@]}" "$failed"
(( failed == 0 ))
