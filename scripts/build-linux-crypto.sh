#!/usr/bin/env bash
set -euo pipefail
[[ $(uname -s) == Linux ]] || exit 1
cd "$(dirname "$0")/.."
target="$(rustc -vV | sed -n 's/^host: //p')"
[[ $target == *-unknown-linux-gnu ]] || { echo "Unsupported target: $target" >&2; exit 1; }
out="$PWD/artifacts/linux-$(uname -m)/bin"
cargo build --manifest-path native/crypto/Cargo.toml --release --locked --target "$target"
mkdir -p "$out"
install -m 755 "native/crypto/target/$target/release/libletsassist_crypto.so" "$out/"
readelf -h "$out/libletsassist_crypto.so"
