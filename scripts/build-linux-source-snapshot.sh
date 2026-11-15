#!/usr/bin/env bash
# Run from the corresponding-source archive, with its app/ and third-party/.
# Uses only vendored sources and the already installed development toolchain.
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD"
snapshot=$(cd .. && pwd)
out="$app/artifacts/linux-$(uname -m)"
[[ ( $(uname -m) == x86_64 || $(uname -m) == aarch64 ) && -d "$snapshot/third-party/crypto-vendor" && -d "$snapshot/third-party/go-vendor" ]] || {
  echo 'Extract the corresponding-source archive and run app/scripts/build-linux-source-snapshot.sh' >&2
  exit 1
}
mkdir -p "$out/bin" "$out/logs"
for name in ffmpeg x264 libyuv; do
  directory="$name-source"
  [[ $name != ffmpeg ]] || directory=ffmpeg-git-source
  if [[ ! -d "$out/$directory" ]]; then cp -a "$snapshot/third-party/$name" "$out/$directory"; fi
done
python3 - "$snapshot/third-party/crypto-vendor" "$out/offline-cargo-config.toml" <<'PY'
import json,pathlib,sys
pathlib.Path(sys.argv[2]).write_text('[source.crates-io]\nreplace-with="vendored-sources"\n'
    '[source.vendored-sources]\ndirectory='+json.dumps(str(pathlib.Path(sys.argv[1]).resolve()))+'\n')
PY
rust_target="$(rustc -vV | sed -n 's/^host: //p')"
cargo --config "$out/offline-cargo-config.toml" build --offline --locked \
  --manifest-path native/crypto/Cargo.toml --release --target "$rust_target"
mkdir -p native/crypto/target/release
cp "native/crypto/target/$rust_target/release/libletsassist_crypto.a" native/crypto/target/release/libletsassist_crypto.a

prefix="$out/software-codecs"
mkdir -p "$prefix"
(
  cd "$out/x264-source"
  ./configure --prefix="$prefix" --enable-static --enable-pic --disable-cli \
    --disable-opencl --bit-depth=8 --chroma-format=420
  make -j"${JOBS:-4}"
  make install
)
cmake -S "$out/libyuv-source" -B "$out/libyuv-build" -G Ninja \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
  -DCMAKE_POLICY_VERSION_MINIMUM=3.5
cmake --build "$out/libyuv-build" --target yuv --parallel "${JOBS:-4}"
mkdir -p "$out/ffmpeg-build"
(
  cd "$out/ffmpeg-build"
  PKG_CONFIG_PATH="$prefix/lib/pkgconfig" "$out/ffmpeg-git-source/configure" \
    --prefix="$out/ffmpeg-runtime" --cc=gcc --target-os=linux \
    --extra-cflags="-I$prefix/include -fPIC" --extra-ldflags="-L$prefix/lib" \
    --disable-everything --disable-autodetect --enable-shared --disable-static \
    --disable-doc --disable-programs --enable-pic --enable-pthreads \
    --enable-gpl --enable-libx264 --pkg-config-flags=--static \
    --enable-vaapi --enable-libdrm --enable-encoder=h264_vaapi,hevc_vaapi,libx264 \
    --enable-decoder=h264,hevc --enable-hwaccel=h264_vaapi,hevc_vaapi \
    --enable-parser=h264,hevc
  make -j"${JOBS:-4}"
  make install
)
cp -a "$out/ffmpeg-runtime/lib/"libavcodec.so* "$out/ffmpeg-runtime/lib/"libavutil.so* \
  "$out/ffmpeg-runtime/lib/"libswscale.so* "$out/bin/"
for library in "$out/bin/libavcodec.so.63" "$out/bin/libavutil.so.61" "$out/bin/libswscale.so.10"; do
  patchelf --set-rpath '$ORIGIN' "$(readlink -f "$library")"
done
bash scripts/build-linux-video.sh
bash scripts/build-linux-capture.sh

if [[ ! -d vendor ]]; then cp -a "$snapshot/third-party/go-vendor" vendor; fi
GOWORK=off GOPROXY=off GOSUMDB=off GOTOOLCHAIN=local CGO_ENABLED=1 CGO_LDFLAGS="-Wl,-rpath,\$ORIGIN" \
  go build -mod=vendor -trimpath -ldflags="-s -w" -o "$out/bin/LetsAssist" ./cmd/letsassist
bash scripts/prepare-linux-runtime.sh
python3 scripts/audit-linux-runtime.py --application
