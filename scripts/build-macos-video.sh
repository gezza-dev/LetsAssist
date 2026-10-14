#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
cd "$(dirname "$0")/.."
scripts/build-macos-ffmpeg.sh
source_dir="$LETSASSIST_MACOS_ARTIFACTS/ffmpeg-9.0.2"
out="$LETSASSIST_MACOS_ARTIFACTS/video-runtime"
mkdir -p "$out"
clang -dynamiclib -arch "$LETSASSIST_MACOS_ARCH" -mmacosx-version-min=12.3 -O2 -Wall -Wextra -Werror \
 -I"$source_dir" native/macos/letsassist_video.c native/macos/letsassist_encoder.c \
 "$LETSASSIST_MACOS_ARTIFACTS/libyuv/libyuv.a" \
 -L"$source_dir/libavcodec" -L"$source_dir/libavutil" -L"$source_dir/libswscale" \
 -lavcodec -lavutil -lswscale -lc++ \
 -framework CoreVideo -framework VideoToolbox -framework CoreFoundation \
 -Wl,-install_name,@rpath/libletsassist_video.dylib -o "$out/libletsassist_video.dylib"
clang -dynamiclib -fobjc-arc -arch "$LETSASSIST_MACOS_ARCH" -mmacosx-version-min=12.3 -O2 -Wall -Wextra -Werror \
 native/macos/letsassist_gpu_video.m -framework AppKit -framework Metal -framework QuartzCore \
 -framework CoreImage -framework CoreVideo \
 -Wl,-install_name,@rpath/libletsassist_gpu_video.dylib -o "$out/libletsassist_gpu_video.dylib"
python3 - "$source_dir" "$out" <<'PY'
from pathlib import Path
import shutil,subprocess,sys
source,out=map(Path,sys.argv[1:])
for pattern in ('libavcodec.*.dylib','libavutil.*.dylib','libswscale.*.dylib'):
    for old in out.glob(pattern):old.unlink()
for folder,major in [('avcodec',63),('avutil',61),('swscale',10)]:
    name=f'lib{folder}.{major}.dylib'
    shutil.copy2(source/f'lib{folder}'/name,out/name)
for path in out.glob('*.dylib'):
    subprocess.run(['install_name_tool','-id','@rpath/'+path.name,str(path)],check=True)
    deps=subprocess.check_output(['otool','-L',str(path)],text=True).splitlines()[2:]
    for line in deps:
        dep=line.strip().split(' (')[0]; name=Path(dep).name
        if (out/name).exists():
            subprocess.run(['install_name_tool','-change',dep,'@loader_path/'+name,str(path)],check=True)
    subprocess.run(['codesign','--force','--sign','-',str(path)],check=True)
PY
printf 'Built macOS VideoToolbox/software decoder runtime.\n'
