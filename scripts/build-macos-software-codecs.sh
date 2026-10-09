#!/usr/bin/env bash
# Private, static CPU codecs: no Homebrew runtime dependency in the bundle.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
cd "$(dirname "$0")/.."
prefix="$LETSASSIST_MACOS_ARTIFACTS/software-codecs"
x264="$LETSASSIST_MACOS_ARTIFACTS/x264-source"
x265="$LETSASSIST_MACOS_ARTIFACTS/x265-source"
x265_revision=1d117bed4747758b51bd2c124d738527e30392cb
x264_revision=0480cb05fa188d37ae87e8f4fd8f1aea3711f7ee
fetch_source() {
 local path="$1" url="$2" revision="$3"
 if [[ ! -d "$path/.git" ]]; then
  git init "$path"
  git -C "$path" remote add origin "$url"
  git -C "$path" fetch --depth 1 origin "$revision"
  git -C "$path" checkout --detach FETCH_HEAD
 fi
 [[ "$(git -C "$path" rev-parse HEAD)" == "$revision" ]] || { echo "Unexpected codec source: $path" >&2; exit 1; }
}
fetch_source "$x264" https://code.videolan.org/videolan/x264.git "$x264_revision"
fetch_source "$x265" https://github.com/videolan/x265.git "$x265_revision"
context="$(shasum -a 256 "$0")
$(xcrun --show-sdk-path)"
if [[ -f "$prefix/.build-context" && "$(cat "$prefix/.build-context")" == "$context" ]]; then exit 0; fi
mkdir -p "$prefix"
(cd "$x264"
 CC="clang -arch $LETSASSIST_MACOS_ARCH" ./configure --host="$LETSASSIST_MACOS_CPU-apple-darwin" --cross-prefix= --prefix="$prefix" --enable-static --enable-pic --disable-cli --disable-opencl --bit-depth=8 --chroma-format=420 --extra-cflags="-arch $LETSASSIST_MACOS_ARCH -mmacosx-version-min=12.3" --extra-ldflags="-arch $LETSASSIST_MACOS_ARCH -mmacosx-version-min=12.3"
 make clean
 make -j6
 make install)
# x265 4.1 uses removed OLD policies with CMake 4. Keep source adaptation
# explicit and reproducible; no change to codec algorithms.
python3 - "$x265/source/CMakeLists.txt" <<'PYCODE'
from pathlib import Path
import sys
p=Path(sys.argv[1]);s=p.read_text()
for policy in ('CMP0025','CMP0054'):
 s=s.replace('cmake_policy(SET '+policy+' OLD)','cmake_policy(SET '+policy+' NEW)')
s=s.replace('if(${CMAKE_CXX_COMPILER_ID} STREQUAL "Clang")','if(CMAKE_CXX_COMPILER_ID MATCHES "^(Apple)?Clang$")')
p.write_text(s)
PYCODE
cmake -S "$x265/source" -B "$LETSASSIST_MACOS_ARTIFACTS/x265-build" \
 -DCMAKE_BUILD_TYPE=Release -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
 -DCMAKE_OSX_ARCHITECTURES="$LETSASSIST_MACOS_ARCH" -DCMAKE_OSX_DEPLOYMENT_TARGET=12.3 \
 -DCMAKE_INSTALL_PREFIX="$prefix" -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
 -DENABLE_SHARED=OFF -DENABLE_CLI=OFF -DENABLE_ASSEMBLY=ON -DHIGH_BIT_DEPTH=OFF \
 -DENABLE_HDR10_PLUS=OFF -DENABLE_LIBNUMA=OFF -DENABLE_SVE=OFF -DENABLE_SVE2=OFF \
 -DENABLE_NEON_DOTPROD=OFF -DENABLE_NEON_I8MM=OFF -DAARCH64_RUNTIME_CPU_DETECT=OFF
cmake --build "$LETSASSIST_MACOS_ARTIFACTS/x265-build" --target x265-static -j6
cmake --install "$LETSASSIST_MACOS_ARTIFACTS/x265-build"
# The private static library uses libc++ and has no runtime dylib dependency.
cat > "$prefix/lib/pkgconfig/x265.pc" <<PC
prefix=$prefix
Name: x265
Description: private static x265 4.1
Version: 4.1
Libs: $prefix/lib/libx265.a -lc++
Cflags: -I$prefix/include
PC
printf '%s' "$context" > "$prefix/.build-context"
