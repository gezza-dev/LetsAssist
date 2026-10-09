#!/usr/bin/env bash
# Synthetic HID boundary and genuine loopback QUIC; no user desktop or TCC changes.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
cd "$(dirname "$0")/.."
out="$LETSASSIST_MACOS_ARTIFACTS/input-diagnostic-tests"
base="${LETSASSIST_INPUT_TEST_RUNTIME:-$HOME/Developer/Builds/LetsAssist/Universal/LetsAssist.app/Contents/Frameworks}"
mkdir -p "$out/units" "$out/units/pump"
clang -arch "$LETSASSIST_MACOS_ARCH" -mmacosx-version-min=12.3 -O2 -fobjc-arc -fblocks -Wall -Wextra -Werror \
 -dynamiclib tests/MacCaptureDiagnosticsFixture.m -framework ScreenCaptureKit -framework ApplicationServices \
 -framework AppKit -framework Foundation -framework CoreMedia -framework CoreVideo -framework CoreImage \
 -framework IOSurface -o "$out/libinputfixture.dylib"
flags=(-B -P"$LETSASSIST_MACOS_CPU" -Tdarwin -WM12.3 -k-no_fixup_chains -k-no_objc_relative_method_lists
 -Fusrc/common -Fusrc/capture -Fusrc/input -Fusrc/video -Fusrc/platform/macos -Fusrc/session
 -Fusrc/security -Fusrc/protocol -Fusrc/transport/msquic -Fusrc/transport -FU"$out/units")
for test in EventTimingTests MacInputDiagnosticsTests MacControlTimingTests;do
 fpc "${flags[@]}" -o"$out/$test" "tests/$test.lpr" > "$out/$test-build.log" 2>&1
done
"$out/EventTimingTests" > "$out/timing.log" 2>&1
"$out/MacInputDiagnosticsTests" "$out/libinputfixture.dylib" > "$out/input.log" 2>&1
python3 - "$out" "$base" <<'PYTEST'
from pathlib import Path
import tempfile,subprocess,sys
out,base=map(Path,sys.argv[1:])
with tempfile.TemporaryDirectory(prefix='letsassist-control-timing-') as fixture:
 with (out/'control.log').open('w') as log:
  r=subprocess.run([str(out/'MacControlTimingTests'),str(base),fixture,'45995' if out.parents[0].name=='macos-arm64' else '45996'],stdout=log,stderr=subprocess.STDOUT,timeout=60)
 if r.returncode:
  print((out/'control.log').read_text());raise SystemExit(r.returncode)
print('PASS timing accumulator, synthetic native input, genuine QUIC receive/dispatch and reconnect')
PYTEST

lazbuild --build-all --ws=cocoa --cpu="$LETSASSIST_MACOS_CPU" --os=darwin \
 --opt=-WM12.3 --opt=-k-no_fixup_chains --opt=-k-no_objc_relative_method_lists \
 --opt="-FU$out/units/pump" --opt="-o$out/MacTransportPumpTests" tests/MacTransportPumpTests.lpi \
 > "$out/pump-build.log" 2>&1
"$out/MacTransportPumpTests" "$base" > "$out/pump.log" 2>&1
printf 'PASS LCL wake/dispatch burst, owner-thread timing, generations and nested event loop (%s)\n' "$LETSASSIST_MACOS_ARCH"
