#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
project_root="$(cd "$(dirname "$0")/.." && pwd)"
source_dir="$project_root/artifacts/macos-arm64/ffmpeg-source"
[[ "$(git -C "$source_dir" rev-parse HEAD)" == 7ba069f4f11d126f52a740156dbab6476a8a865a ]]
stamp="$project_root/artifacts/macos-arm64/ffmpeg-build-context.txt"
# Make does not track compiler flags. Discard generated objects if the build
# policy, compiler or SDK changes; otherwise keep the ordinary incremental build.
context="$(shasum -a 256 "${BASH_SOURCE[0]}")
$MACOSX_DEPLOYMENT_TARGET
$(xcrun --show-sdk-path)
$(xcrun --show-sdk-version)
$(clang --version)"
cd "$source_dir"
if [[ ! -f "$stamp" || "$(cat "$stamp")" != "$context" ]]; then
  if [[ -f ffbuild/config.mak ]]; then make distclean; fi
  ./configure --cc=clang --cxx=clang++ --arch=aarch64 --target-os=darwin \
    --extra-cflags="-arch arm64 -mmacosx-version-min=$MACOSX_DEPLOYMENT_TARGET" \
    --extra-cxxflags="-arch arm64 -mmacosx-version-min=$MACOSX_DEPLOYMENT_TARGET" \
    --extra-ldflags="-arch arm64 -mmacosx-version-min=$MACOSX_DEPLOYMENT_TARGET" \
    --disable-everything --disable-autodetect --enable-shared --disable-static --disable-doc \
    --enable-ffmpeg --enable-ffprobe --enable-videotoolbox \
    --enable-encoder=h264_videotoolbox,hevc_videotoolbox,rawvideo \
    --enable-decoder=h264,hevc,rawvideo --enable-hwaccel=h264_videotoolbox,hevc_videotoolbox \
    --enable-parser=h264,hevc --enable-demuxer=h264,hevc,rawvideo \
    --enable-muxer=h264,hevc,rawvideo,null --enable-protocol=file --enable-filter=scale,format
fi
make -j6
printf '%s' "$context" > "$stamp"
