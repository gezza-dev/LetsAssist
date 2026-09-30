#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
project_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project_root"
out="$project_root/artifacts/macos-arm64"
mkdir -p "$out/logs" "$out/units/video"
# Build and test sequentially: never replace a dylib loaded by a running test.
scripts/build-macos-video.sh > "$out/logs/video-native-build.log" 2>&1
python3 -u tests/mac_video_native.py > "$out/logs/mac-video-native.log" 2>&1
clang -O2 -Wall -Wextra -Werror -I"$out/ffmpeg-source" \
  tests/MacVideoFPEnvTests.c -L"$out/video-runtime" \
  -lavcodec.62 -lavutil.60 -lswscale.9 -Wl,-rpath,"$out/video-runtime" \
  -o "$out/bin/MacVideoFPEnvTests"
"$out/bin/MacVideoFPEnvTests" > "$out/logs/mac-video-fpenv.log" 2>&1
"${FPC:-/usr/local/bin/fpc}" -B -gl -WM26.0 -k-no_fixup_chains -k-no_objc_relative_method_lists \
  -Fusrc/common -Fusrc/protocol -Fusrc/session \
  -Fusrc/security -Fusrc/transport/msquic -Fusrc/platform/macos -Fusrc/video \
  -Fusrc/input -Fusrc/capture -FU"$out/units/video" \
  -o"$out/bin/MacVideoSessionTests" tests/MacVideoSessionTests.lpr \
  > "$out/logs/mac-video-session-build.log" 2>&1
umask 077
identity_dir="$(mktemp -d "$out/video-test-identity.XXXXXX")"
trap 'rm -rf "$identity_dir"' EXIT
for codec in h264 hevc; do
  for mode in hardware software; do
    set --
    [[ "$mode" == hardware ]] || set -- --software
  "$out/bin/MacVideoSessionTests" "$out/bin" "$out/video-runtime" "$identity_dir" \
    "$out/video-fixtures/$codec.packets" "${LETSASSIST_TEST_PORT:-45993}" "$@" \
    > "$out/logs/mac-video-session-$codec-$mode.log" 2>&1
    printf 'PASS: %s %s authenticated QUIC video pipeline\n' "$codec" "$mode"
  done
done
