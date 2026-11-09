#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/artifacts/linux-$(uname -m)"
multiarch="$(dpkg-architecture -qDEB_HOST_MULTIARCH)"
qt_headers="${LETSASSIST_QT_HEADERS:-/usr/include/$multiarch/qt5}"
[[ -f "$qt_headers/QtWidgets/QOpenGLWidget" ]] || qt_headers="$out/qt-development/sysroot/usr/include/$multiarch/qt5"
c++ -std=c++17 -fPIC -O1 -g -Wall -Wextra -Werror \
  -I"$qt_headers" -I"$qt_headers/QtCore" -I"$qt_headers/QtGui" -I"$qt_headers/QtWidgets" \
  tests/LinuxGpuVideoNativeTests.cpp -L"$out/bin" -lletsassist_video \
  -l:libQt5Widgets.so.5 -l:libQt5Gui.so.5 -l:libQt5Core.so.5 \
  -Wl,-rpath,"$out/bin" -o "$out/bin/LinuxGpuVideoNativeTests"
for mode in --h264 --hevc --unaligned; do
  QT_QPA_PLATFORM=wayland "$out/bin/LinuxGpuVideoNativeTests" "$mode"
done

QT_SCALE_FACTOR_ROUNDING_POLICY=PassThrough QT_QPA_PLATFORM=wayland "$out/bin/LinuxGpuVideoNativeTests" --unaligned
