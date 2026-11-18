#!/usr/bin/env bash
set -euo pipefail
[[ $(uname -s) == Linux ]] || exit 1
cd "$(dirname "$0")/.."
out="$PWD/artifacts/linux-$(uname -m)"
mkdir -p "$out/bin"
library=$(mktemp "$out/bin/.libletsassist_video.XXXXXX.so")
objects=
cleanup() {
  rm -f "$library"
  if [[ -n $objects ]]; then rm -rf "$objects"; fi
}
trap cleanup EXIT
objects=$(mktemp -d "$out/.video-objects.XXXXXX")
read -ra display_flags <<< "$(pkg-config --cflags egl glesv2 x11 xfixes wayland-client wayland-egl)"
read -ra display_libs <<< "$(pkg-config --libs egl glesv2 x11 xfixes wayland-client wayland-egl)"
cc -c -fPIC -O2 -Wall -Wextra -Werror -fstack-protector-strong \
  -I"$out/ffmpeg-runtime/include" native/linux/letsassist_video.c -o "$objects/decoder.o"
cc -c -fPIC -O2 -Wall -Wextra -Werror -fstack-protector-strong \
  -I"$out/ffmpeg-runtime/include" native/linux/letsassist_encoder.c -o "$objects/encoder.o"
cc -c -fPIC -O2 -Wall -Wextra -Werror -fstack-protector-strong \
  native/linux/letsassist_egl_interop.c -o "$objects/interop.o"
cc -c -fPIC -O2 -Wall -Wextra -Werror -fstack-protector-strong \
  "${display_flags[@]}" native/linux/letsassist_egl_present.c -o "$objects/present.o"
c++ -shared "$objects/decoder.o" "$objects/encoder.o" "$objects/interop.o" "$objects/present.o" \
  "$out/libyuv-build/libyuv.a" -L"$out/bin" -lavcodec -lavutil -lswscale -lva -lm \
  "${display_libs[@]}" \
  -Wl,-z,relro,-z,now -Wl,-rpath,'$ORIGIN' -Wl,-soname,libletsassist_video.so \
  -o "$library"
chmod 755 "$library"
mv -f "$library" "$out/bin/libletsassist_video.so"
