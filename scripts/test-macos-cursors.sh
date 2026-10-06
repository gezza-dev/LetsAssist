#!/usr/bin/env bash
# Classify snapshots and exercise the real viewer; never warp the user's pointer.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
cd "$(dirname "$0")/.."
out="$LETSASSIST_MACOS_ARTIFACTS/cursor-tests"
mkdir -p "$out/units"
clang -arch "$LETSASSIST_MACOS_ARCH" -mmacosx-version-min=12.3 -fobjc-arc -fblocks \
 -Wall -Wextra -Werror -DLETSASSIST_CURSOR_TEST native/macos/letsassist_cursor.m \
 -framework AppKit -framework ApplicationServices -o "$out/MacCursorNativeTests"
"$out/MacCursorNativeTests" > "$out/native-tests.log" 2>&1
lazbuild --ws=cocoa --cpu="$LETSASSIST_MACOS_CPU" --os=darwin \
 --opt="-WM12.3 -k-no_fixup_chains -k-no_objc_relative_method_lists -Fu$PWD/src/session -Fu$PWD/src/protocol -Fu$PWD/src/security -Fu$PWD/src/transport -Fu$PWD/src/transport/msquic -FU$out/units -o$out/MacVideoFormInputTests" \
 tests/MacVideoFormInputTests.lpi > "$out/viewer-build.log" 2>&1
"$out/MacVideoFormInputTests" > "$out/viewer-tests.log" 2>&1
printf 'PASS native snapshot resize classification and viewer cursor/input/DPI/fullscreen/toolbar\n'
