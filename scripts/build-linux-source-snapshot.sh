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
objcopy --remove-section=.llvmbc --remove-section=.llvmcmd --remove-section='.llvm.lto*' --remove-section='.gnu.lto_*' \
  native/crypto/target/release/libletsassist_crypto.a

bash scripts/build-linux-video-dependencies.sh "$snapshot"
bash scripts/build-linux-video.sh
bash scripts/build-linux-capture.sh

if [[ ! -d vendor ]]; then cp -a "$snapshot/third-party/go-vendor" vendor; fi
GOWORK=off GOPROXY=off GOSUMDB=off GOTOOLCHAIN=local CGO_ENABLED=1 CGO_LDFLAGS="-Wl,-rpath,\$ORIGIN" \
  go build -mod=vendor -trimpath -ldflags="-s -w" -o "$out/bin/LetsAssist" ./cmd/letsassist
bash scripts/prepare-linux-runtime.sh
python3 scripts/audit-linux-runtime.py --application
