#!/usr/bin/env bash
# Same codec versions as the other platforms; upstream Git source is pinned
# separately because the release archive host may be unreachable.
set -euo pipefail
[[ $(uname -s) == Linux ]] || exit 1
cd "$(dirname "$0")/.."
out="$PWD/artifacts/linux-$(uname -m)"
prefix="$out/software-codecs"
snapshot=${1:-}
mkdir -p "$out" "$prefix"
prepare_source() {
  local name=$1 path=$2 archive_name=${3:-$1} url revision
  if [[ -n "$snapshot" ]]; then
    if [[ ! -d "$path" ]]; then cp -a "$snapshot/third-party/$archive_name" "$path"; fi
    return
  fi
  readarray -t pin < <(python3 - "$name" <<'PY'
import json,sys
p=json.load(open('dependencies/linux-video.lock.json'))[sys.argv[1]]
print(p['git']); print(p['commit'])
PY
)
  url=${pin[0]}; revision=${pin[1]}
  if [[ ! -d $path/.git ]]; then
    git init "$path"
    git -C "$path" remote add origin "$url"
    git -C "$path" fetch --depth 1 origin "$revision"
    git -C "$path" checkout --detach FETCH_HEAD
  fi
  [[ $(git -C "$path" rev-parse HEAD) == "$revision" ]] || exit 1
  [[ -z $(git -C "$path" status --porcelain --untracked-files=no) ]] || {
    echo "Refusing modified $name source" >&2; exit 1;
  }
}
prepare_source x264 "$out/x264-source"
prepare_source libyuv "$out/libyuv-source"
prepare_source ffmpeg "$out/ffmpeg-git-source"
prepare_source nvCodecHeaders "$out/nv-codec-headers-source" nv-codec-headers
(
  cd "$out/x264-source"
  ./configure --prefix="$prefix" --enable-static --enable-pic --disable-cli \
    --disable-opencl --bit-depth=8 --chroma-format=420
  make -j"${JOBS:-4}"
  make install
)
cmake -S "$out/libyuv-source" -B "$out/libyuv-build" -G Ninja \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
  -DCMAKE_POLICY_VERSION_MINIMUM=3.5
cmake --build "$out/libyuv-build" --target yuv --parallel "${JOBS:-4}"
make -C "$out/nv-codec-headers-source" install PREFIX="$prefix" LIBDIR=lib
mkdir -p "$out/ffmpeg-build"
(
  cd "$out/ffmpeg-build"
  PKG_CONFIG_PATH="$prefix/lib/pkgconfig" "$out/ffmpeg-git-source/configure" \
    --prefix="$out/ffmpeg-runtime" --cc=gcc --target-os=linux \
    --extra-cflags="-I$prefix/include -fPIC" --extra-ldflags="-L$prefix/lib" \
    --disable-everything --disable-autodetect --enable-shared --disable-static \
    --disable-doc --disable-programs --enable-pic --enable-pthreads \
    --enable-gpl --enable-libx264 --pkg-config-flags=--static \
    --enable-vaapi --enable-libdrm --enable-ffnvcodec --enable-nvenc --enable-nvdec \
    --enable-encoder=h264_vaapi,hevc_vaapi,h264_nvenc,hevc_nvenc,libx264 \
    --enable-decoder=h264,hevc --enable-hwaccel=h264_vaapi,hevc_vaapi,h264_nvdec,hevc_nvdec \
    --enable-parser=h264,hevc
  for encoder in H264_VAAPI HEVC_VAAPI H264_NVENC HEVC_NVENC LIBX264; do
    grep -Fx "#define CONFIG_${encoder}_ENCODER 1" config_components.h
  done
  for accelerator in H264_VAAPI HEVC_VAAPI H264_NVDEC HEVC_NVDEC; do
    grep -Fx "#define CONFIG_${accelerator}_HWACCEL 1" config_components.h
  done
  make -j"${JOBS:-4}"
  make install
)
mkdir -p "$out/bin"
cp -a "$out/ffmpeg-runtime/lib/"libavcodec.so* "$out/ffmpeg-runtime/lib/"libavutil.so* \
  "$out/ffmpeg-runtime/lib/"libswscale.so* "$out/bin/"
# Only packaged libraries, never compiler caches, resolve these dependencies.
for library in "$out/bin/libavcodec.so.63" "$out/bin/libavutil.so.61" "$out/bin/libswscale.so.10"; do
  patchelf --set-rpath '$ORIGIN' "$(readlink -f "$library")"
done
