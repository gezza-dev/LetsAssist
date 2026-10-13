#!/usr/bin/env bash
# Private, static CPU codecs: no Homebrew runtime dependency in the bundle.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
cd "$(dirname "$0")/.."
prefix="$LETSASSIST_MACOS_ARTIFACTS/software-codecs"
x264="$LETSASSIST_MACOS_ARTIFACTS/x264-source"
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
context="$(shasum -a 256 "$0")
$(xcrun --show-sdk-path)"
if [[ -f "$prefix/.build-context" && "$(cat "$prefix/.build-context")" == "$context" ]]; then exit 0; fi
mkdir -p "$prefix"
(cd "$x264"
 CC="clang -arch $LETSASSIST_MACOS_ARCH" ./configure --host="$LETSASSIST_MACOS_CPU-apple-darwin" --cross-prefix= --prefix="$prefix" --enable-static --enable-pic --disable-cli --disable-opencl --bit-depth=8 --chroma-format=420 --extra-cflags="-arch $LETSASSIST_MACOS_ARCH -mmacosx-version-min=12.3" --extra-ldflags="-arch $LETSASSIST_MACOS_ARCH -mmacosx-version-min=12.3"
 make clean
 make -j6
 make install)
# Remove obsolete private x265 products so future builds cannot link them.
rm -f "$prefix/lib/libx265.a" "$prefix/lib/pkgconfig/x265.pc" "$prefix/include/x265.h" "$prefix/include/x265_config.h"
printf '%s' "$context" > "$prefix/.build-context"
