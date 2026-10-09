#!/usr/bin/env bash
# Reproducible macOS dependency set validated with Surface/Callback/Metal.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
cd "$(dirname "$0")/.."
bash scripts/build-macos-software-codecs.sh
software_prefix="$LETSASSIST_MACOS_ARTIFACTS/software-codecs"
export PKG_CONFIG_PATH="$software_prefix/lib/pkgconfig"
export PKG_CONFIG_LIBDIR="$software_prefix/lib/pkgconfig"
ref="$PWD/artifacts/video-dependencies"
source_dir="$LETSASSIST_MACOS_ARTIFACTS/ffmpeg-7.1.1"
yuv_build="$LETSASSIST_MACOS_ARTIFACTS/libyuv"
python3 - "$ref" "$LETSASSIST_MACOS_ARCH" "$source_dir" <<'PY'
from pathlib import Path
from urllib.request import urlopen
import hashlib, io, sys, tarfile, subprocess
root=Path(sys.argv[1]);root.mkdir(parents=True,exist_ok=True)
def unpack(data,path):
    archive=tarfile.open(fileobj=io.BytesIO(data))
    for member in archive.getmembers():
        if member.name.startswith('/') or '..' in Path(member.name).parts or member.issym() or member.islnk():
            raise SystemExit('Unsafe dependency archive member')
    archive.extractall(path)
ff=Path(sys.argv[3])
if not ff.exists():
    data=urlopen('https://codeload.github.com/FFmpeg/FFmpeg/tar.gz/refs/tags/n7.1.1').read()
    if hashlib.sha512(data).hexdigest()!='6b9a5ee501be41d6abc7579a106263b31f787321cbc45dedee97abf992bf8236cdb2394571dd256a74154f4a20018d429ae7e7f0409611ddc4d6f529d924d175':
        raise SystemExit('Unexpected FFmpeg source')
    unpack(data,root);(root/'FFmpeg-n7.1.1').rename(ff)
yuv=root/'libyuv'
if not yuv.exists():
    data=urlopen('https://chromium.googlesource.com/libyuv/libyuv/+archive/0faf8dd0e004520a61a603a4d2996d5ecc80dc3f.tar.gz').read()
    yuv.mkdir();unpack(data,yuv)
(ff/'VERSION').write_text('7.1.1\n') # Avoid deriving the enclosing app's Git tag.
header=ff/'libavutil/ffversion.h'
if header.exists() and '"7.1.1"' not in header.read_text():
    header.unlink()
    (ff/'.version').unlink(missing_ok=True)
PY
cmake -S "$ref/libyuv" -B "$yuv_build" -DCMAKE_BUILD_TYPE=Release \
 -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DCMAKE_OSX_ARCHITECTURES="$LETSASSIST_MACOS_ARCH" \
 -DCMAKE_OSX_DEPLOYMENT_TARGET=12.3
cmake --build "$yuv_build" --target yuv -j6
python3 scripts/prepare-macos-vt-rate.py "$source_dir"
context="$(shasum -a 256 scripts/build-macos-ffmpeg.sh scripts/build-macos-software-codecs.sh native/macos/letsassist_vt_rate.inc native/macos/letsassist_vt_encoder.h)
$(xcrun --show-sdk-path)"
if [[ ! -f "$source_dir/.letsassist-build-context" || "$(cat "$source_dir/.letsassist-build-context")" != "$context" ]]; then
 (cd "$source_dir"
  if [[ -f ffbuild/config.mak ]]; then make distclean; fi
  ./configure --cc=clang --arch="$LETSASSIST_MACOS_CPU" --target-os=darwin \
   --extra-cflags="-arch $LETSASSIST_MACOS_ARCH -mmacosx-version-min=12.3 -I$software_prefix/include" \
   --extra-ldflags="-arch $LETSASSIST_MACOS_ARCH -mmacosx-version-min=12.3 -L$software_prefix/lib" \
   --disable-everything --disable-autodetect --enable-shared --disable-static --disable-doc \
   --enable-gpl --enable-libx264 --enable-libx265 --pkg-config-flags=--static --enable-videotoolbox --enable-encoder=h264_videotoolbox,hevc_videotoolbox,libx264,libx265 \
   --enable-decoder=h264,hevc --enable-hwaccel=h264_videotoolbox,hevc_videotoolbox \
   --enable-parser=h264,hevc --disable-programs)
fi
make -C "$source_dir" -j6
printf '%s' "$context" > "$source_dir/.letsassist-build-context"
