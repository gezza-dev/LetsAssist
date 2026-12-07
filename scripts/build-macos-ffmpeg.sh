#!/usr/bin/env bash
# Reproducible macOS dependency set validated with Surface/Callback/Metal.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
cd "$(dirname "$0")/.."
bash scripts/build-macos-software-codecs.sh
software_prefix="$LETSASSIST_MACOS_ARTIFACTS/software-codecs"
export PKG_CONFIG_PATH="$software_prefix/lib/pkgconfig"
export PKG_CONFIG_LIBDIR="$software_prefix/lib/pkgconfig"
ref="${LETSASSIST_MACOS_ARTIFACTS_ROOT:-$PWD/artifacts}/video-dependencies"
source_dir="$LETSASSIST_MACOS_ARTIFACTS/ffmpeg-9.0.2"
yuv_build="$LETSASSIST_MACOS_ARTIFACTS/libyuv"
python3 - "$ref" "$LETSASSIST_MACOS_ARCH" "$source_dir" <<'PY'
from pathlib import Path
from urllib.request import Request, urlopen
import hashlib, io, shutil, subprocess, sys, tarfile, time
root=Path(sys.argv[1]);root.mkdir(parents=True,exist_ok=True)
def fetch(url, attempts=6):
    last_err = None
    for i in range(attempts):
        try:
            req = Request(url, headers={'User-Agent': 'LetsAssist-CI/1.0'})
            with urlopen(req, timeout=60) as resp:
                return resp.read()
        except Exception as exc:
            last_err = exc
            if i + 1 < attempts:
                time.sleep(min(30, 3 * (i + 1)))
    raise last_err
def unpack(data,path):
    archive=tarfile.open(fileobj=io.BytesIO(data))
    for member in archive.getmembers():
        if member.name.startswith('/') or '..' in Path(member.name).parts or member.issym() or member.islnk():
            raise SystemExit('Unsafe dependency archive member')
    archive.extractall(path)
ff=Path(sys.argv[3])
if not ff.exists():
    data=fetch('https://ffmpeg.org/releases/ffmpeg-9.0.2.tar.xz')
    if hashlib.sha256(data).hexdigest()!='8c3850283eb25fa026482078a04051e0be17347b09ef81a0849bec15a96e002e':
        raise SystemExit('Unexpected FFmpeg source')
    (root/'ffmpeg-9.0.2.tar.xz').write_bytes(data)
    unpack(data,root);(root/'ffmpeg-9.0.2').rename(ff)
yuv=root/'libyuv'
if not yuv.exists():
    yuv_rev='0faf8dd0e004520a61a603a4d2996d5ecc80dc3f'
    try:
        data=fetch(f'https://chromium.googlesource.com/libyuv/libyuv/+archive/{yuv_rev}.tar.gz')
        yuv.mkdir();unpack(data,yuv)
    except Exception:
        shutil.rmtree(yuv, ignore_errors=True)
        subprocess.run(['git', 'clone', '--no-checkout', 'https://chromium.googlesource.com/libyuv/libyuv', str(yuv)], check=True)
        subprocess.run(['git', '-C', str(yuv), 'checkout', '--detach', yuv_rev], check=True)
(ff/'VERSION').write_text('9.0.2\n')
header=ff/'libavutil/ffversion.h'
if header.exists() and '"9.0.2"' not in header.read_text():
    header.unlink()
    (ff/'.version').unlink(missing_ok=True)
PY
cmake -S "$ref/libyuv" -B "$yuv_build" -DCMAKE_BUILD_TYPE=Release \
 -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DCMAKE_OSX_ARCHITECTURES="$LETSASSIST_MACOS_ARCH" \
 -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0
cmake --build "$yuv_build" --target yuv -j6
python3 scripts/prepare-macos-vt-rate.py "$source_dir"
context="$(shasum -a 256 scripts/build-macos-ffmpeg.sh scripts/build-macos-software-codecs.sh scripts/prepare-macos-vt-rate.py native/macos/letsassist_vt_rate.inc native/macos/letsassist_vt_encoder.h)
$(xcrun --show-sdk-path)"
if [[ ! -f "$source_dir/.letsassist-build-context" || "$(cat "$source_dir/.letsassist-build-context")" != "$context" ]]; then
 (cd "$source_dir"
  if [[ -f ffbuild/config.mak ]]; then make distclean; fi
  ./configure --cc=clang --arch="$LETSASSIST_MACOS_CPU" --target-os=darwin \
   --extra-cflags="-arch $LETSASSIST_MACOS_ARCH -mmacosx-version-min=13.0 -I$software_prefix/include" \
   --extra-ldflags="-arch $LETSASSIST_MACOS_ARCH -mmacosx-version-min=13.0 -L$software_prefix/lib" \
   --disable-everything --disable-autodetect --enable-shared --disable-static --disable-doc \
   --enable-gpl --enable-libx264 --pkg-config-flags=--static --enable-videotoolbox --enable-encoder=h264_videotoolbox,hevc_videotoolbox,libx264 \
   --enable-decoder=h264,hevc --enable-hwaccel=h264_videotoolbox,hevc_videotoolbox \
   --enable-parser=h264,hevc --disable-programs)
fi
make -C "$source_dir" -j6
printf '%s' "$context" > "$source_dir/.letsassist-build-context"
