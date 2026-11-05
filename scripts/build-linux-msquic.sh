#!/usr/bin/env bash
set -euo pipefail
[[ $(uname -s) == Linux ]] || exit 1
cd "$(dirname "$0")/.."
out="$PWD/artifacts/linux-$(uname -m)"
source_dir="$out/msquic-source"
readarray -t pin < <(python3 - <<'PY'
import json
p=json.load(open('dependencies/msquic.lock.json'))
print(p['tag']); print(p['commit'])
PY
)
if [[ ! -d $source_dir/.git ]]; then
  git clone --depth 1 --branch "${pin[0]}" https://github.com/microsoft/msquic.git "$source_dir"
fi
[[ $(git -C "$source_dir" rev-parse HEAD) == "${pin[1]}" ]] || exit 1
[[ -z $(git -C "$source_dir" status --porcelain --untracked-files=no) ]] || {
  echo 'Refusing modified MsQuic source' >&2; exit 1;
}
git -C "$source_dir" submodule update --init --depth 1 submodules/quictls
cmake -S "$source_dir" -B "$out/msquic-build" -G Ninja \
  -DCMAKE_BUILD_TYPE=Release -DQUIC_BUILD_TEST=OFF -DQUIC_BUILD_PERF=OFF \
  -DQUIC_BUILD_TOOLS=OFF -DQUIC_ENABLE_LOGGING=OFF -DQUIC_TLS_LIB=quictls
cmake --build "$out/msquic-build" --parallel "${JOBS:-4}"
mkdir -p "$out/bin"
cp -a "$out/msquic-build/bin/Release/"libmsquic.so* "$out/bin/"
readelf -d "$out/bin/libmsquic.so"
