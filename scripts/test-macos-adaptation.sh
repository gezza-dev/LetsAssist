#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=artifacts/macos-arm64
mkdir -p "$out/units/adaptation" "$out/bin" "$out/logs"
scripts/build-macos-capture.sh > "$out/logs/adaptation-native-build.log" 2>&1
clang -arch arm64 -fobjc-arc -O2 -Wall -Wextra -Werror -DLETSASSIST_PROCESS_METRICS_TEST \
 native/macos/letsassist_process_metrics.m -framework Foundation -o "$out/bin/MacProcessClockTests"
"$out/bin/MacProcessClockTests" > "$out/logs/adaptation-clock-tests.log" 2>&1
cat "$out/logs/adaptation-clock-tests.log"
for name in ProcessMetricsTests VideoSenderAdaptationTests VideoEncodingTests VideoTransportPressureTests VideoSenderPressureTests MacProcessMetricsTests MacAdaptiveSenderTests; do
 "${FPC:-/usr/local/bin/fpc}" -gl -Fusrc/common -Fusrc/capture -Fusrc/video -Fusrc/input \
  -Fusrc/session -Fusrc/security -Fusrc/protocol -Fusrc/transport/msquic -Fusrc/platform/macos \
  -FU"$out/units/adaptation" -o"$out/bin/$name" "tests/$name.lpr" > "$out/logs/adaptation-$name-build.log" 2>&1
 if [[ "$name" != MacAdaptiveSenderTests ]]; then
  "$out/bin/$name" "$PWD/$out/capture-runtime/libletsassist_capture.dylib" > "$out/logs/adaptation-$name-tests.log" 2>&1
  cat "$out/logs/adaptation-$name-tests.log"
 fi
done
cp "$out/msquic-macos-build/bin/Release/libmsquic.dylib" "$out/bin/"
cp native/crypto/target/release/libletsassist_crypto.dylib "$out/bin/"
python3 - <<'PY'
from pathlib import Path
import subprocess,tempfile
out=Path.cwd()/'artifacts/macos-arm64'
with tempfile.TemporaryDirectory(prefix='letsassist-adaptation-',dir='/private/tmp') as fixture:
 with (out/'logs/adaptation-native-tests.log').open('w') as log:
  result=subprocess.run([str(out/'bin/MacAdaptiveSenderTests'),str(out/'bin'),str(out/'video-runtime'),fixture],stdout=log,stderr=subprocess.STDOUT)
 print((out/'logs/adaptation-native-tests.log').read_text());raise SystemExit(result.returncode)
PY
