#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=artifacts/macos-arm64
mkdir -p "$out/units/receiver-control" "$out/bin" "$out/logs"
for name in VideoReceiverControlTests VideoEncodingTests MacAdaptiveSenderTests; do
 "${FPC:-/usr/local/bin/fpc}" -gl -Fusrc/common -Fusrc/capture -Fusrc/video -Fusrc/input \
  -Fusrc/session -Fusrc/security -Fusrc/protocol -Fusrc/transport/msquic -Fusrc/platform/macos \
  -FU"$out/units/receiver-control" -o"$out/bin/$name" "tests/$name.lpr" \
  > "$out/logs/receiver-control-$name-build.log" 2>&1
 if [[ "$name" != MacAdaptiveSenderTests ]]; then
  "$out/bin/$name" > "$out/logs/receiver-control-$name-tests.log" 2>&1
  cat "$out/logs/receiver-control-$name-tests.log"
 fi
done
cp "$out/msquic-macos-build/bin/Release/libmsquic.dylib" "$out/bin/"
cp native/crypto/target/release/libletsassist_crypto.dylib "$out/bin/"
python3 - <<'PY'
from pathlib import Path
import subprocess,tempfile
out=Path.cwd()/'artifacts/macos-arm64'
with tempfile.TemporaryDirectory(prefix='letsassist-receiver-control-',dir='/private/tmp') as fixture:
 with (out/'logs/receiver-control-native-tests.log').open('w') as log:
  result=subprocess.run([str(out/'bin/MacAdaptiveSenderTests'),str(out/'bin'),str(out/'video-runtime'),fixture],stdout=log,stderr=subprocess.STDOUT)
 print((out/'logs/receiver-control-native-tests.log').read_text());raise SystemExit(result.returncode)
PY
# GUI checks use the original LFM without network or credential side effects.
for name in MacStatusLedTests MacPasswordFieldTests; do
 "${LAZBUILD:-$(command -v lazbuild)}" --ws=cocoa --cpu=aarch64 --os=darwin \
  "tests/$name.lpi" > "$out/logs/receiver-control-$name-build.log" 2>&1
 "$out/bin/$name" > "$out/logs/receiver-control-$name-tests.log" 2>&1
 cat "$out/logs/receiver-control-$name-tests.log"
done
