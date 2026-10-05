#!/usr/bin/env bash
# Synthetic credentials and loopback proxy servers; no production settings.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
cd "$(dirname "$0")/.."
out="$LETSASSIST_MACOS_ARTIFACTS/compatibility-tests"
mkdir -p "$out" "$LETSASSIST_MACOS_ARTIFACTS/logs"
scripts/build-macos-netbird.sh
"${LETSASSIST_SWIFTC:-$(xcrun -f swiftc)}" -sdk "$(xcrun --show-sdk-path)" -O -warnings-as-errors \
  -D LETSASSIST_TEST_ACCESS -target "$LETSASSIST_MACOS_ARCH-apple-macosx12.3" -emit-library \
  native/macos/letsassist_user_vault.swift -o "$out/libvault.dylib"
clang -dynamiclib -arch "$LETSASSIST_MACOS_ARCH" -mmacosx-version-min=12.3 \
  -DLETSASSIST_TEST_ACCESS -fobjc-arc -O2 -Wall -Wextra -Werror \
  -framework Foundation -framework Network native/macos/letsassist_http.m -o "$out/libhttp.dylib"
clang -dynamiclib -arch "$LETSASSIST_MACOS_ARCH" -mmacosx-version-min=12.3 \
  -O2 -Wall -Wextra -Werror -framework Security -framework CoreFoundation \
  -L"$out" -lvault native/macos/letsassist_network.c -o "$out/libnetwork.dylib"
/usr/bin/arch -"$LETSASSIST_MACOS_ARCH" /usr/bin/env \
  DYLD_FRAMEWORK_PATH="${LETSASSIST_TEST_FRAMEWORK_PATH:-}" \
  DYLD_LIBRARY_PATH="${LETSASSIST_TEST_LIBRARY_PATH:-}" \
  "${LETSASSIST_TEST_PYTHON:-$(xcrun -f python3)}" -u tests/MacCompatibilityTests.py
mkdir -p "$LETSASSIST_MACOS_ARTIFACTS/units/compatibility-video"
"${FPC:-/usr/local/bin/fpc}" -B -P"$LETSASSIST_MACOS_CPU" -Tdarwin -WM12.3 \
  -k-no_fixup_chains -k-no_objc_relative_method_lists \
  -Fusrc/common -Fusrc/capture -Fusrc/video -Fusrc/input -Fusrc/platform/macos \
  -FU"$LETSASSIST_MACOS_ARTIFACTS/units/compatibility-video" \
  -o"$LETSASSIST_MACOS_ARTIFACTS/bin/MacReceiverBackendTests" tests/MacReceiverBackendTests.lpr \
  > "$LETSASSIST_MACOS_ARTIFACTS/logs/compatibility-video-build.log" 2>&1
"$LETSASSIST_MACOS_ARTIFACTS/bin/MacReceiverBackendTests" \
  "$LETSASSIST_MACOS_ARTIFACTS/capture-runtime/libletsassist_capture.dylib" \
  "$LETSASSIST_MACOS_ARTIFACTS/video-runtime/libletsassist_video.dylib" --retina
clang -arch "$LETSASSIST_MACOS_ARCH" -mmacosx-version-min=12.3 -fobjc-arc \
  -O2 -Wall -Wextra -Werror -DLETSASSIST_SESSION_ACTIVITY_TEST \
  native/macos/letsassist_process_metrics.m -framework Foundation \
  -o "$LETSASSIST_MACOS_ARTIFACTS/bin/MacSessionActivityTests"
"$LETSASSIST_MACOS_ARTIFACTS/bin/MacSessionActivityTests"
for name in MacProcessMetricsTests MacReceiverSessionTests; do
  "${FPC:-/usr/local/bin/fpc}" -B -P"$LETSASSIST_MACOS_CPU" -Tdarwin -WM12.3 \
    -k-no_fixup_chains -k-no_objc_relative_method_lists \
    -Fusrc/common -Fusrc/capture -Fusrc/video -Fusrc/input -Fusrc/platform/macos \
    -Fusrc/session -Fusrc/security -Fusrc/protocol -Fusrc/transport/msquic \
    -FU"$LETSASSIST_MACOS_ARTIFACTS/units/compatibility-video" \
    -o"$LETSASSIST_MACOS_ARTIFACTS/bin/$name" "tests/$name.lpr" \
    > "$LETSASSIST_MACOS_ARTIFACTS/logs/compatibility-$name-build.log" 2>&1
done
"$LETSASSIST_MACOS_ARTIFACTS/bin/MacProcessMetricsTests" \
  "$LETSASSIST_MACOS_ARTIFACTS/capture-runtime/libletsassist_capture.dylib"
cp "$LETSASSIST_MACOS_ARTIFACTS/msquic-macos-build/bin/Release/libmsquic.dylib" \
  "$LETSASSIST_MACOS_ARTIFACTS/bin/"
python3 - <<'PYSESSION'
from pathlib import Path
import os, subprocess, tempfile
out = Path(os.environ["LETSASSIST_MACOS_ARTIFACTS"])
with tempfile.TemporaryDirectory(prefix="letsassist-session-activity-") as fixture:
    result = subprocess.run([str(out / "bin/MacReceiverSessionTests"),
        str(out / "bin"), str(out / "video-runtime"), fixture])
    raise SystemExit(result.returncode)
PYSESSION
clang -arch "$LETSASSIST_MACOS_ARCH" -mmacosx-version-min=12.3 -fobjc-arc -fblocks \
  -O2 -Wall -Wextra -Werror -DLETSASSIST_DISPLAY_TEST native/macos/letsassist_capture.m \
  -framework ScreenCaptureKit -framework AppKit -framework ApplicationServices \
  -framework CoreVideo -framework CoreMedia -framework CoreImage -framework IOSurface -o "$LETSASSIST_MACOS_ARTIFACTS/bin/MacRetinaCaptureTests"
"$LETSASSIST_MACOS_ARTIFACTS/bin/MacRetinaCaptureTests"
cd native/netbird
GOARCH="$LETSASSIST_MACOS_GOARCH" CGO_ENABLED=1 \
  CGO_CFLAGS="-arch $LETSASSIST_MACOS_ARCH -mmacosx-version-min=12.3" \
  CGO_LDFLAGS="-arch $LETSASSIST_MACOS_ARCH -mmacosx-version-min=12.3" \
  go test github.com/netbirdio/netbird/util/letsassistproxy -count=1
