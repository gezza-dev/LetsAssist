#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=artifacts/macos-arm64
mkdir -p "$out/units/display" "$out/logs" "$out/bin"
lazbuild_bin="${LAZBUILD:-$(command -v lazbuild)}"
clang -arch arm64 -fobjc-arc -fblocks -Wall -Wextra -Werror -DLETSASSIST_DISPLAY_TEST \
  native/macos/letsassist_capture.m -framework ScreenCaptureKit -framework ApplicationServices \
  -framework AppKit -framework Foundation -framework CoreMedia -framework CoreVideo \
  -o "$out/bin/MacDisplayNativeTests"
"$out/bin/MacDisplayNativeTests" > "$out/logs/display-native-tests.log" 2>&1
cat "$out/logs/display-native-tests.log"
scripts/build-macos-capture.sh > "$out/logs/display-native-build.log" 2>&1
"${FPC:-/usr/local/bin/fpc}" -gl -Fusrc/common -Fusrc/capture \
  -FU"$out/units/display" -o"$out/bin/DisplayPreferenceTests" tests/DisplayPreferenceTests.lpr \
  > "$out/logs/display-preference-build.log" 2>&1
"$out/bin/DisplayPreferenceTests" > "$out/logs/display-preference-tests.log" 2>&1
cat "$out/logs/display-preference-tests.log"
"$lazbuild_bin" --ws=cocoa --cpu=aarch64 --os=darwin tests/MacCaptureMonitorTests.lpi \
  > "$out/logs/display-controller-build.log" 2>&1
python3 - <<'PY'
from pathlib import Path
import subprocess,tempfile
out=Path.cwd()/'artifacts/macos-arm64'
with tempfile.TemporaryDirectory(prefix='letsassist-displays-',dir='/private/tmp') as fixture:
    with (out/'logs/display-controller-tests.log').open('w') as log:
        result=subprocess.run([str(out/'bin/MacCaptureMonitorTests'),fixture,
          str(out/'capture-runtime/libletsassist_capture.dylib')],stdout=log,stderr=subprocess.STDOUT)
    print((out/'logs/display-controller-tests.log').read_text())
    raise SystemExit(result.returncode)
PY
