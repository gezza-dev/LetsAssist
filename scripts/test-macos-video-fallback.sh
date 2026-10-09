#!/usr/bin/env bash
# Fault injection and synthetic pixels only. The production bundle is untouched.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
cd "$(dirname "$0")/.."
source_dir="$LETSASSIST_MACOS_ARTIFACTS/ffmpeg-7.1.1"
out="$LETSASSIST_MACOS_ARTIFACTS/video-fallback-tests"
mkdir -p "$out/runtime" "$out/units"
cp "$LETSASSIST_MACOS_ARTIFACTS/video-runtime/"*.dylib "$out/runtime"
cp "$LETSASSIST_MACOS_ARTIFACTS/capture-runtime/"*.dylib "$out/runtime"
clang -dynamiclib -arch "$LETSASSIST_MACOS_ARCH" -mmacosx-version-min=12.3 -O2 -Wall -Wextra -Werror -I"$source_dir" -include tests/MacVideoFaults.h native/macos/letsassist_video.c native/macos/letsassist_encoder.c tests/MacVideoFaults.c "$LETSASSIST_MACOS_ARTIFACTS/libyuv/libyuv.a" -L"$source_dir/libavcodec" -L"$source_dir/libavutil" -L"$source_dir/libswscale" -lavcodec -lavutil -lswscale -lc++ -framework CoreVideo -framework VideoToolbox -framework CoreFoundation -Wl,-install_name,@rpath/libletsassist_video.dylib -o "$out/runtime/libletsassist_video.dylib"
python3 - "$out/runtime/libletsassist_video.dylib" <<'PY'
import subprocess,sys
from pathlib import Path
p=Path(sys.argv[1])
for line in subprocess.check_output(['otool','-L',str(p)],text=True).splitlines()[2:]:
    dep=line.strip().split(' (')[0];name=Path(dep).name
    if (p.parent/name).exists():subprocess.run(['install_name_tool','-change',dep,'@loader_path/'+name,str(p)],check=True)
subprocess.run(['codesign','--force','--sign','-',str(p)],check=True)
PY
clang -dynamiclib -arch "$LETSASSIST_MACOS_ARCH" -mmacosx-version-min=12.3 -fobjc-arc -O2 tests/MacCaptureSurfaceFixture.m -framework Foundation -framework CoreVideo -o "$out/runtime/libsurface_fixture.dylib"
fpc -B -gl -P"$LETSASSIST_MACOS_CPU" -Tdarwin -WM12.3 -k-no_fixup_chains -k-no_objc_relative_method_lists -Fusrc/common -Fusrc/capture -Fusrc/video -Fusrc/platform/macos -Fusrc/session -Fusrc/security -Fusrc/protocol -Fusrc/transport -Fusrc/input -FU"$out/units" -o"$out/MacVideoFallbackTests" tests/MacVideoFallbackTests.lpr > "$out/build.log" 2>&1
"$out/MacVideoFallbackTests" "$out/runtime" > "$out/tests.log" 2> "$out/native.log"
cat "$out/tests.log"
