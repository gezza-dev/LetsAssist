#!/usr/bin/env bash
set -euo pipefail
[[ $(uname -s) == Linux ]] || exit 1
cd "$(dirname "$0")/.."
out="$PWD/artifacts/linux-$(uname -m)"
library=$(mktemp "$out/bin/.libletsassist_video.XXXXXX.so")
trap 'rm -f "$library"' EXIT
cc -shared -fPIC -O2 -Wall -Wextra -Werror -fstack-protector-strong \
  -I"$out/ffmpeg-runtime/include" native/linux/letsassist_video.c native/linux/letsassist_encoder.c \
  "$out/libyuv-build/libyuv.a" -L"$out/bin" -lavcodec -lavutil -lswscale -lstdc++ -lm \
  -Wl,-z,relro,-z,now -Wl,-rpath,'$ORIGIN' -Wl,-soname,libletsassist_video.so \
  -o "$library"
chmod 755 "$library"
# Keep any active session mapped to its original inode until it disconnects.
mv -f "$library" "$out/bin/libletsassist_video.so"
