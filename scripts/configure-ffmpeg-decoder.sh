#!/usr/bin/env bash
set -euo pipefail
cd "$1"
export PKG_CONFIG_PATH="$3/lib/pkgconfig;$2"
./configure --target-os=mingw32 --arch=x86_64 --cc=gcc --cxx=g++ --pkg-config=pkgconf \
  --disable-everything --enable-gpl --enable-libx264 --enable-amf --enable-nvenc --enable-ffnvcodec --enable-encoder=hevc_qsv,h264_qsv,libx264,h264_amf,hevc_amf,h264_nvenc,hevc_nvenc --enable-decoder=hevc,h264 \
  --enable-parser=hevc,h264 --enable-bsf=trace_headers --enable-libvpl --enable-d3d11va --enable-hwaccel=h264_d3d11va,h264_d3d11va2,hevc_d3d11va,hevc_d3d11va2 \
  --enable-shared --disable-static --disable-programs --disable-doc \
  --disable-avformat --disable-avdevice --disable-avfilter --disable-swscale \
  --disable-swresample --disable-network --disable-pthreads --enable-w32threads \
  --extra-cflags="-I$3/include" --extra-ldflags=-static-libgcc
