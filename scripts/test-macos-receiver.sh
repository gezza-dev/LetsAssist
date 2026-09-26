#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=artifacts/macos-arm64
mkdir -p "$out/units/receiver" "$out/logs"
clang -arch arm64 -fobjc-arc -fblocks -Wall -Wextra -Werror -DLETSASSIST_CURSOR_TEST \
  native/macos/letsassist_cursor.m -framework AppKit -framework ApplicationServices \
  -o "$out/bin/MacCursorNativeTests"
"$out/bin/MacCursorNativeTests"
/usr/local/bin/fpc -gl -Fusrc/common -Fusrc/capture -Fusrc/video -Fusrc/input -Fusrc/platform/macos \
  -FU"$out/units/receiver" -o"$out/bin/MacReceiverBackendTests" tests/MacReceiverBackendTests.lpr \
  > "$out/logs/receiver-tests-build.log" 2>&1
"$out/bin/MacReceiverBackendTests" "$PWD/$out/capture-runtime/libletsassist_capture.dylib" \
  "$PWD/$out/video-runtime/libletsassist_video.dylib" "$@"
/usr/local/bin/fpc -gl -Fusrc/common -Fusrc/capture -Fusrc/video -Fusrc/input -Fusrc/platform/macos \
  -Fusrc/session -Fusrc/security -Fusrc/protocol -Fusrc/transport/msquic \
  -FU"$out/units/receiver" -o"$out/bin/MacReceiverSessionTests" tests/MacReceiverSessionTests.lpr \
  > "$out/logs/receiver-session-tests-build.log" 2>&1
fixture_dir="$(mktemp -d "${TMPDIR:-/tmp}/letsassist-receiver.XXXXXX")"
trap 'rm -rf "$fixture_dir"' EXIT
"$out/bin/MacReceiverSessionTests" "$PWD/$out/bin" "$PWD/$out/video-runtime" "$fixture_dir"
