#!/usr/bin/env bash
set -euo pipefail
[[ $(uname -s) == Linux ]] || exit 1
cd "$(dirname "$0")/.."
out="$PWD/artifacts/linux-$(uname -m)"
mkdir -p "$out/bin"
library=$(mktemp "$out/bin/.libletsassist_video.XXXXXX.so")
trap 'rm -f "$library"' EXIT
objects=$(mktemp -d "$out/.video-objects.XXXXXX")
cc -c -fPIC -O2 -Wall -Wextra -Werror -fstack-protector-strong \
  -I"$out/ffmpeg-runtime/include" native/linux/letsassist_video.c -o "$objects/decoder.o"
cc -c -fPIC -O2 -Wall -Wextra -Werror -fstack-protector-strong \
  -I"$out/ffmpeg-runtime/include" native/linux/letsassist_encoder.c -o "$objects/encoder.o"
cc -c -fPIC -O2 -Wall -Wextra -Werror -fstack-protector-strong \
  native/linux/letsassist_egl_interop.c -o "$objects/interop.o"
c++ -shared "$objects/decoder.o" "$objects/encoder.o" "$objects/interop.o" \
  "$out/libyuv-build/libyuv.a" -L"$out/bin" -lavcodec -lavutil -lswscale -lva -lm \
  -Wl,-z,relro,-z,now -Wl,-rpath,'$ORIGIN' -Wl,-soname,libletsassist_video.so \
  -o "$library"
python3 - "$objects" <<'PY_CLEAN'
import shutil,sys
shutil.rmtree(sys.argv[1])
PY_CLEAN
chmod 755 "$library"
mv -f "$library" "$out/bin/libletsassist_video.so"
