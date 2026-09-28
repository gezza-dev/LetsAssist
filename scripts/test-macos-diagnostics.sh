#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=artifacts/macos-arm64
mkdir -p "$out/units/diagnostics" "$out/bin" "$out/logs"
for name in LogArchiveIOTests LogCompressionTests LogArchiveTests LogArchiveWindowTests LogArchiveCompressionTransferTests SessionLogTests SessionTests MacDiagnosticChannelTests; do
  "${FPC:-/usr/local/bin/fpc}" -gl -Fusrc/common -Fusrc/capture -Fusrc/video -Fusrc/input \
    -Fusrc/session -Fusrc/security -Fusrc/protocol -Fusrc/transport/msquic -Fusrc/platform/macos \
    -FU"$out/units/diagnostics" -o"$out/bin/$name" "tests/$name.lpr" \
    > "$out/logs/diagnostics-$name-build.log" 2>&1
  if [[ "$name" != MacDiagnosticChannelTests ]]; then
    "$out/bin/$name" > "$out/logs/diagnostics-$name-tests.log" 2>&1
    cat "$out/logs/diagnostics-$name-tests.log"
  fi
done
"$out/bin/LogArchiveTests" --compressed > "$out/logs/diagnostics-compressed-tests.log" 2>&1
cp "${LETSASSIST_MSQUIC_LIBRARY:-$out/msquic-macos-build/bin/Release/libmsquic.dylib}" "$out/bin/libmsquic.dylib"
cp native/crypto/target/release/libletsassist_crypto.dylib "$out/bin/"
python3 - <<'PY'
from pathlib import Path
import subprocess, tempfile, os
out=Path.cwd()/'artifacts/macos-arm64'
with tempfile.TemporaryDirectory(prefix='letsassist-diagnostics-',dir='/private/tmp') as fixture:
    with (out/'logs/diagnostics-native-tests.log').open('w') as log:
        result=subprocess.run([str(out/'bin/MacDiagnosticChannelTests'),str(out/'bin'),fixture,
          os.environ.get('LETSASSIST_TEST_PORT','45994')],stdout=log,stderr=subprocess.STDOUT)
    print((out/'logs/diagnostics-native-tests.log').read_text())
    raise SystemExit(result.returncode)
PY
