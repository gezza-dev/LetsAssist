#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
out="$root/artifacts/windows-x64-video"
lock="$root/dependencies/linux-video.lock.json"
mkdir -p "$out"/{tools,work,ffmpeg,sources}

toolchain=llvm-mingw-20261104-ucrt-ubuntu-22.04-x86_64
curl -fsSL --retry 3 "https://github.com/mstorsjo/llvm-mingw/releases/download/20261104/$toolchain.tar.xz" -o "$out/tools/$toolchain.tar.xz"
echo "919380403de87dca3c581c2053230cd298af5e891286628ba0613b7fed370926  $out/tools/$toolchain.tar.xz" | sha256sum -c -
tar -xf "$out/tools/$toolchain.tar.xz" -C "$out/tools"
export PATH="$out/tools/$toolchain/bin:$PATH"

target=x86_64-w64-mingw32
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

vpl="$out/work/libvpl"
vpl_revision="$(jq -er .onevpl.commit "$lock")"
vpl_prefix="$out/work/onevpl-install"
git clone --no-checkout "$(jq -er .onevpl.git "$lock")" "$vpl"
git -C "$vpl" checkout --detach "$vpl_revision"
git -C "$vpl" archive --format=tar.gz --prefix=libvpl/ "$vpl_revision" > "$out/sources/libvpl-$vpl_revision.tar.gz"
# MinGW's UCRT already provides the secure wide-string functions.
sed -i 's/^#if _MSC_VER < 1400$/#if defined(_MSC_VER) \&\& _MSC_VER < 1400/' \
    "$vpl/libvpl/src/windows/mfx_dispatcher_defs.h"
cmake -S "$vpl" -B "$out/work/onevpl-build" \
    -DCMAKE_SYSTEM_NAME=Windows -DCMAKE_C_COMPILER="$target-clang" -DCMAKE_CXX_COMPILER="$target-clang++" \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$vpl_prefix" -DCMAKE_INSTALL_LIBDIR=lib \
    -DBUILD_SHARED_LIBS=ON -DBUILD_TESTS=OFF -DBUILD_EXAMPLES=OFF -DINSTALL_EXAMPLES=OFF \
    -DCMAKE_SHARED_LINKER_FLAGS=-static
cmake --build "$out/work/onevpl-build" --parallel "$jobs"
cmake --install "$out/work/onevpl-build"
cp "$vpl_prefix/bin/libvpl.dll" "$out/ffmpeg/"
cp "$vpl/LICENSE" "$out/ffmpeg/Intel-oneVPL-LICENSE.txt"
cp "$vpl/LICENSE" "$out/sources/Intel-oneVPL-LICENSE.txt"

vendor_prefix="$out/work/vendor-headers"
mkdir -p "$vendor_prefix/include/AMF" "$vendor_prefix/lib/pkgconfig"
for dep in amf nvCodecHeaders; do
    repo="$out/work/$dep"
    revision="$(jq -er --arg dep "$dep" '.[$dep].commit' "$lock")"
    tag="$(jq -er --arg dep "$dep" '.[$dep].tag' "$lock")"
    git clone --depth 1 --filter=blob:none --sparse --branch "$tag" \
        "$(jq -er --arg dep "$dep" '.[$dep].git' "$lock")" "$repo"
    if [[ "$(git -C "$repo" rev-parse HEAD)" != "$revision" ]]; then
        echo "Unexpected $dep revision" >&2
        exit 1
    fi
done
amf="$out/work/amf"
nvcodec="$out/work/nvCodecHeaders"
git -C "$amf" sparse-checkout set amf/public/include
git -C "$nvcodec" sparse-checkout set include
cp -R "$amf/amf/public/include/." "$vendor_prefix/include/AMF/"
make -C "$nvcodec" install PREFIX="$vendor_prefix" LIBDIR=lib
git -C "$amf" archive --format=tar.gz --prefix=amf/ HEAD amf/public/include LICENSE.txt > "$out/sources/amf-$(
    git -C "$amf" rev-parse HEAD).tar.gz"
git -C "$nvcodec" archive --format=tar.gz --prefix=nv-codec-headers/ HEAD > "$out/sources/nv-codec-headers-$(
    git -C "$nvcodec" rev-parse HEAD).tar.gz"

version="$(jq -er .ffmpeg.version "$lock")"
archive="$out/sources/ffmpeg-$version.tar.xz"
curl -fsSL --retry 3 "$(jq -er .ffmpeg.archive "$lock")" -o "$archive"
echo "$(jq -er .ffmpeg.archiveSha256 "$lock")  $archive" | sha256sum -c -
tar -xf "$archive" -C "$out/work"
ffmpeg="$out/work/ffmpeg-$version"
patch="$root/tools/hevc/patches/bitrate-limit-v6.patch"
vendor_patch="$root/tools/hevc/patches/windows-multivendor-rate.patch"
(
    cd "$ffmpeg"
    patch -p1 < "$patch"
    patch -p1 < "$vendor_patch"
    if ! PKG_CONFIG_LIBDIR="$prefix/lib/pkgconfig:$vpl_prefix/lib/pkgconfig:$vendor_prefix/lib/pkgconfig" ./configure \
        --target-os=mingw32 --arch=x86_64 --enable-cross-compile \
        --cross-prefix="$target-" --cc="$target-clang" --cxx="$target-clang++" \
        --disable-autodetect --disable-everything --enable-gpl --enable-libx264 --enable-libvpl \
        --pkg-config=pkg-config --pkg-config-flags=--static --extra-cflags="-I$vendor_prefix/include" \
        --enable-amf --enable-nvenc --enable-ffnvcodec --enable-mediafoundation \
        --enable-encoder=libx264,h264_qsv,hevc_qsv,h264_mf,hevc_mf,h264_amf,hevc_amf,h264_nvenc,hevc_nvenc \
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
    for encoder in LIBX264 H264_QSV HEVC_QSV H264_MF HEVC_MF H264_AMF HEVC_AMF H264_NVENC HEVC_NVENC; do
        grep -Fx "#define CONFIG_${encoder}_ENCODER 1" config_components.h
    done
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
cp "$patch" "$vendor_patch" "$lock" "$0" "$out/sources/"
