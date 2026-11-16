#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
out="$root/artifacts/windows-arm64-video"
lock="$root/dependencies/linux-video.lock.json"
mkdir -p "$out"/{tools,work,ffmpeg,sources,fixtures}

toolchain=llvm-mingw-20261104-ucrt-ubuntu-22.04-x86_64
curl -fsSL --retry 3 "https://github.com/mstorsjo/llvm-mingw/releases/download/20261104/$toolchain.tar.xz" -o "$out/tools/$toolchain.tar.xz"
echo "919380403de87dca3c581c2053230cd298af5e891286628ba0613b7fed370926  $out/tools/$toolchain.tar.xz" | sha256sum -c -
tar -xf "$out/tools/$toolchain.tar.xz" -C "$out/tools"
export PATH="$out/tools/$toolchain/bin:$PATH"

target=aarch64-w64-mingw32
prefix="$out/work/x264-install"
jobs="${JOBS:-2}"
x264_revision="$(jq -er .x264.commit "$lock")"
x264="$out/work/x264"
git clone --no-checkout "$(jq -er .x264.git "$lock")" "$x264"
git -C "$x264" checkout --detach "$x264_revision"
git -C "$x264" archive --format=tar.gz --prefix=x264/ "$x264_revision" > "$out/sources/x264-$x264_revision.tar.gz"
(
    cd "$x264"
    CC="$target-clang" AR="$target-ar" RANLIB="$target-ranlib" STRIP="$target-strip" \
        ./configure --host="$target" --prefix="$prefix" --enable-static \
        --disable-cli --disable-opencl --bit-depth=8
    make -j"$jobs"
    make install-lib-static install-lib-dev
)

version="$(jq -er .ffmpeg.version "$lock")"
archive="$out/sources/ffmpeg-$version.tar.xz"
curl -fsSL --retry 3 "$(jq -er .ffmpeg.archive "$lock")" -o "$archive"
echo "$(jq -er .ffmpeg.archiveSha256 "$lock")  $archive" | sha256sum -c -
tar -xf "$archive" -C "$out/work"
ffmpeg="$out/work/ffmpeg-$version"
patch="$root/tools/hevc/patches/bitrate-limit-v6.patch"
(
    cd "$ffmpeg"
    patch -p1 < "$patch"
    if ! PKG_CONFIG_LIBDIR="$prefix/lib/pkgconfig" ./configure \
        --target-os=mingw32 --arch=aarch64 --enable-cross-compile \
        --cross-prefix="$target-" --cc="$target-clang" --cxx="$target-clang++" \
        --disable-autodetect --disable-everything --enable-gpl --enable-libx264 \
        --pkg-config=pkg-config --pkg-config-flags=--static --enable-encoder=libx264,h264_mf,hevc_mf \
        --enable-mediafoundation \
        --enable-decoder=h264,hevc --enable-parser=h264,hevc \
        --enable-d3d11va --enable-hwaccel=h264_d3d11va,h264_d3d11va2,hevc_d3d11va,hevc_d3d11va2 \
        --enable-shared --disable-static --disable-programs --disable-doc \
        --disable-avformat --disable-avdevice --disable-avfilter --disable-swscale \
        --disable-swresample --disable-network --enable-w32threads; then
        tail -n 100 ffbuild/config.log
        exit 1
    fi
    for accelerator in H264_D3D11VA H264_D3D11VA2 HEVC_D3D11VA HEVC_D3D11VA2; do
        grep -Fx "#define CONFIG_${accelerator}_HWACCEL 1" config_components.h
    done
    grep -Fx '#define CONFIG_H264_MF_ENCODER 1' config_components.h
    grep -Fx '#define CONFIG_HEVC_MF_ENCODER 1' config_components.h
    make -j"$jobs"
)

codec="$(jq -er .ffmpeg.abi.avcodec "$lock")"
util="$(jq -er .ffmpeg.abi.avutil "$lock")"
cp "$ffmpeg/libavcodec/avcodec-$codec.dll" "$ffmpeg/libavutil/avutil-$util.dll" "$out/ffmpeg/"
"$target-clang++" -std=c++17 -O2 -shared -static -idirafter "$ffmpeg" \
    "$root/native/ffmpeg/letsassist_ffmpeg.cpp" \
    "$root/native/ffmpeg/letsassist_ffmpeg_decoder.cpp" \
    "$ffmpeg/libavcodec/libavcodec.dll.a" "$ffmpeg/libavutil/libavutil.dll.a" \
    -o "$out/ffmpeg/letsassist_ffmpeg.dll"
"$target-clang++" -std=c++17 -O2 -shared -static \
    "$root/native/windows/letsassist_win_capture.cpp" \
    -ld3d11 -ldxgi -lgdi32 -luser32 \
    -o "$out/ffmpeg/letsassist_capture.dll"
"$target-clang++" -std=c++17 -O2 -shared -static \
    "$root/native/windows/letsassist_win_mf.cpp" \
    -lmfplat -lmfuuid -lole32 -lwmcodecdspuuid -lstrmiids \
    -o "$out/ffmpeg/letsassist_mf.dll"
cp "$patch" "$lock" "$0" "$out/sources/"
