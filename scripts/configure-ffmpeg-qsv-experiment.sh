#!/usr/bin/env bash
# Run via Git Bash. Arguments: source tree, Windows path to pkgconfig directory.
set -euo pipefail
cd "$1"
export PKG_CONFIG_PATH="$2"
./configure --target-os=mingw32 --arch=x86_64 --cc=gcc --cxx=g++ --pkg-config=pkgconf \
  --disable-everything --enable-encoder=hevc_qsv --enable-decoder=hevc \
  --enable-parser=hevc --enable-bsf=trace_headers --enable-libvpl --enable-d3d11va \
  --enable-shared --disable-static --disable-programs --disable-doc \
  --disable-avformat --disable-avdevice --disable-avfilter --disable-swscale \
  --disable-swresample --disable-network --disable-pthreads --enable-w32threads \
  --extra-ldflags=-static-libgcc
