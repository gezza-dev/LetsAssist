#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=artifacts/macos-arm64
mkdir -p "$out/units/file-transfer" "$out/logs" "$out/bin"
lazbuild_bin="${LAZBUILD:-$(command -v lazbuild)}"
"$lazbuild_bin" --ws=cocoa --cpu=aarch64 --os=darwin tests/MacFileTransferTests.lpi \
  > "$out/logs/file-transfer-build.log" 2>&1
"$out/bin/MacFileTransferTests" > "$out/logs/file-transfer-tests.log" 2>&1
cat "$out/logs/file-transfer-tests.log"
"${FPC:-/usr/local/bin/fpc}" -gl -Fusrc/common -Fusrc/protocol -Fusrc/session -Fusrc/security \
  -Fusrc/transport/msquic -Fusrc/platform/macos -Fusrc/video -Fusrc/input -Fusrc/capture \
  -FU"$out/units/file-transfer" -o"$out/bin/MacFileChannelTests" tests/MacFileChannelTests.lpr \
  > "$out/logs/file-channel-build.log" 2>&1
cp "${LETSASSIST_MSQUIC_LIBRARY:-$out/msquic-macos-build/bin/Release/libmsquic.dylib}" "$out/bin/libmsquic.dylib"
cp native/crypto/target/release/libletsassist_crypto.dylib "$out/bin/"
# An isolated test identity, never the installed application's credentials.
python3 - <<'PY'
from pathlib import Path
import os, subprocess, tempfile
root=Path.cwd(); out=root/'artifacts/macos-arm64'
with tempfile.TemporaryDirectory(prefix='letsassist-file-channel-',dir='/private/tmp') as fixture:
    with (out/'logs/file-channel-tests.log').open('w') as log:
        result=subprocess.run([str(out/'bin/MacFileChannelTests'), str(out/'bin'), fixture,
                               os.environ.get('LETSASSIST_TEST_PORT','45993')],
                              stdout=log,stderr=subprocess.STDOUT)
    print((out/'logs/file-channel-tests.log').read_text())
    raise SystemExit(result.returncode)
PY
