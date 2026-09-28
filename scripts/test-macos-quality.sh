#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=artifacts/macos-arm64
mkdir -p "$out/units/quality" "$out/logs" "$out/bin"
fpc_bin="${FPC:-/usr/local/bin/fpc}"
lazbuild_bin="${LAZBUILD:-$(command -v lazbuild)}"
for name in SessionVideoQualityTests VideoEncodingTests SessionTests MacVideoQualityNativeTests; do
  "$fpc_bin" -gl -Fusrc/common -Fusrc/capture -Fusrc/video -Fusrc/input -Fusrc/platform/macos \
    -Fusrc/session -Fusrc/security -Fusrc/protocol -Fusrc/transport/msquic -Fusrc/transport \
    -FU"$out/units/quality" -o"$out/bin/$name" "tests/$name.lpr" \
    > "$out/logs/quality-$name-build.log" 2>&1
  if [[ "$name" == MacVideoQualityNativeTests ]]; then
    "$out/bin/$name" "$PWD/$out/video-runtime/libletsassist_video.dylib" > "$out/logs/quality-$name-tests.log" 2>&1
  else
    "$out/bin/$name" > "$out/logs/quality-$name-tests.log" 2>&1
  fi
  cat "$out/logs/quality-$name-tests.log"
done
"$lazbuild_bin" --ws=cocoa --cpu=aarch64 --os=darwin tests/MacSessionQualityMonitorTests.lpi \
  > "$out/logs/quality-monitor-build.log" 2>&1
python3 - <<'PY'
from pathlib import Path
import subprocess, tempfile
out=Path.cwd()/'artifacts/macos-arm64'
with tempfile.TemporaryDirectory(prefix='letsassist-quality-',dir='/private/tmp') as fixture:
    with (out/'logs/quality-monitor-tests.log').open('w') as log:
        result=subprocess.run([str(out/'bin/MacSessionQualityMonitorTests'),fixture],stdout=log,stderr=subprocess.STDOUT)
    print((out/'logs/quality-monitor-tests.log').read_text())
    raise SystemExit(result.returncode)
PY
