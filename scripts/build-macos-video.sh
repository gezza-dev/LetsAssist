#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
project_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project_root"
"$project_root/scripts/build-macos-ffmpeg.sh"
source_dir="$project_root/artifacts/macos-arm64/ffmpeg-source"
out="$project_root/artifacts/macos-arm64/video-runtime"
[[ "$(git -C "$source_dir" rev-parse HEAD)" == 7ba069f4f11d126f52a740156dbab6476a8a865a ]]
mkdir -p "$out"
clang -dynamiclib -arch arm64 -O2 -Wall -Wextra -Werror \
  -I"$source_dir" native/macos/letsassist_video.c native/macos/letsassist_encoder.c \
  -L"$source_dir/libavcodec" -L"$source_dir/libavutil" -L"$source_dir/libswscale" \
  -lavcodec -lavutil -lswscale -Wl,-install_name,@rpath/libletsassist_video.dylib \
  -o "$out/libletsassist_video.dylib"
python3 - "$source_dir" "$out" <<'PY'
from pathlib import Path
import shutil,subprocess,sys
source,out=map(Path,sys.argv[1:])
for folder,major in [('avcodec',62),('avutil',60),('swscale',9)]:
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
