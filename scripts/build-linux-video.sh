#!/usr/bin/env bash
set -euo pipefail
[[ $(uname -s) == Linux ]] || exit 1
cd "$(dirname "$0")/.."
out="$PWD/artifacts/linux-$(uname -m)"
library=$(mktemp "$out/bin/.libletsassist_video.XXXXXX.so")
trap 'rm -f "$library"' EXIT
multiarch="$(dpkg-architecture -qDEB_HOST_MULTIARCH)"
qt_headers="${LETSASSIST_QT_HEADERS:-/usr/include/$multiarch/qt5}"
if [[ ! -f "$qt_headers/QtWidgets/QOpenGLWidget" ]]; then
  qt_headers="$out/qt-development/sysroot/usr/include/$multiarch/qt5"
fi
[[ -f "$qt_headers/QtWidgets/QOpenGLWidget" ]] || { echo 'Install qtbase5-dev or set LETSASSIST_QT_HEADERS' >&2; exit 1; }
objects=$(mktemp -d "$out/.video-objects.XXXXXX")
cc -c -fPIC -O2 -Wall -Wextra -Werror -fstack-protector-strong \
  -I"$out/ffmpeg-runtime/include" native/linux/letsassist_video.c -o "$objects/decoder.o"
cc -c -fPIC -O2 -Wall -Wextra -Werror -fstack-protector-strong \
  -I"$out/ffmpeg-runtime/include" native/linux/letsassist_encoder.c -o "$objects/encoder.o"
c++ -c -std=c++17 -fPIC -O2 -Wall -Wextra -Werror -Wno-misleading-indentation -fstack-protector-strong \
  -I"$qt_headers" -I"$qt_headers/QtCore" -I"$qt_headers/QtGui" -I"$qt_headers/QtWidgets" \
  $(pkg-config --cflags libdrm) native/linux/letsassist_gpu_present.cpp -o "$objects/presenter.o"
c++ -shared "$objects/decoder.o" "$objects/encoder.o" "$objects/presenter.o" \
  "$out/libyuv-build/libyuv.a" -L"$out/bin" -lavcodec -lavutil -lswscale -lva -lEGL \
  -l:libQt5Widgets.so.5 -l:libQt5Gui.so.5 -l:libQt5Core.so.5 -lm \
  -Wl,-z,relro,-z,now -Wl,-rpath,'$ORIGIN' -Wl,-soname,libletsassist_video.so \
  -o "$library"
python3 - "$objects" <<'PY_CLEAN'
import shutil,sys
shutil.rmtree(sys.argv[1])
PY_CLEAN
chmod 755 "$library"
# Keep any active session mapped to its original inode until it disconnects.
mv -f "$library" "$out/bin/libletsassist_video.so"
