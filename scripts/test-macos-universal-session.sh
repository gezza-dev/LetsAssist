#!/usr/bin/env bash
# Authenticated loopback sessions using the normal sender and native encoder.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
cd "$(dirname "$0")/.."
out="$LETSASSIST_MACOS_ARTIFACTS/universal-tests"
base="${LETSASSIST_MACOS_OUTPUT:-${LETSASSIST_UNIVERSAL_BUILD_ROOT:-$HOME/Developer/Builds/LetsAssist}/macos-$LETSASSIST_MACOS_ARCH}/LetsAssist.app/Contents/Frameworks"
mkdir -p "$out/session-runtime" "$out/units/session" "$out/tests"
cp "$base/"*.dylib "$out/session-runtime/"
clang -dynamiclib -arch "$LETSASSIST_MACOS_ARCH" -mmacosx-version-min=12.3 -fobjc-arc -O2 \
 tests/MacCaptureSurfaceFixture.m -framework Foundation -framework CoreVideo \
 -o "$out/session-runtime/libletsassist_surface_fixture.dylib"
selection=()
[[ "$LETSASSIST_MACOS_ARCH" != arm64 ]] || selection=(-dLETSASSIST_CODEC_SELECTION_TEST)
fpc -B -gl -P"$LETSASSIST_MACOS_CPU" -Tdarwin -WM12.3 -k-no_fixup_chains -k-no_objc_relative_method_lists \
 ${selection[@]+"${selection[@]}"} \
 -Fusrc/common -Fusrc/capture -Fusrc/video -Fusrc/input -Fusrc/platform/macos \
 -Fusrc/session -Fusrc/security -Fusrc/protocol -Fusrc/transport/msquic -Fusrc/transport \
 -FU"$out/units/session" -o"$out/tests/MacReceiverSessionTests" tests/MacReceiverSessionTests.lpr > "$out/session-build.log" 2>&1
python3 - "$out" "$base" <<'PY'
from pathlib import Path
import tempfile,subprocess,sys
out,base=map(Path,sys.argv[1:])
with tempfile.TemporaryDirectory(prefix='letsassist-universal-session-') as fixture:
 with (out/'session-tests.log').open('w') as log, (out/'session-native.log').open('w') as native:
  r=subprocess.run([str(out/'tests/MacReceiverSessionTests'),str(base),str(out/'session-runtime'),fixture],stdout=log,stderr=native,timeout=180)
if r.returncode:raise SystemExit(r.returncode)
print('PASS production adaptive Surface/Callback sender: authentication, five reconnects, static refresh, worker failure/cleanup')
PY
