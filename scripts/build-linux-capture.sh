#!/usr/bin/env bash
set -euo pipefail
[[ $(uname -s) == Linux ]] || exit 1
cd "$(dirname "$0")/.."
out="$PWD/artifacts/linux-$(uname -m)/bin"
mkdir -p "$out"
read -ra cflags <<< "$(pkg-config --cflags gio-unix-2.0 libpipewire-0.3 libei-1.0 x11 xext xfixes xtst xrandr pangocairo cairo-xlib)"
read -ra libs <<< "$(pkg-config --libs gio-unix-2.0 libpipewire-0.3 libei-1.0 x11 xext xfixes xtst xrandr pangocairo cairo-xlib)"
library=$(mktemp "$out/.libletsassist_capture.XXXXXX.so")
trap 'rm -f "$library"' EXIT
cc -shared -fPIC -O2 -Wall -Wextra -Werror -Wno-misleading-indentation -fstack-protector-strong \
  -Wl,-z,relro,-z,now -Wl,-rpath,'$ORIGIN' -Wl,-soname,libletsassist_capture.so \
  "${cflags[@]}" native/linux/letsassist_wayland.c native/linux/letsassist_x11.c "${libs[@]}" -pthread \
  -o "$library"
chmod 755 "$library"
mv -f "$library" "$out/libletsassist_capture.so"
