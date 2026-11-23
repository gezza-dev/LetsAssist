#!/usr/bin/env bash
set -euo pipefail
[[ $(uname -s) == Linux ]] || exit 1
cd "$(dirname "$0")/.."
target="$(rustc -vV | sed -n 's/^host: //p')"
[[ $target == *-unknown-linux-gnu ]] || { echo "Unsupported target: $target" >&2; exit 1; }
cargo build --manifest-path native/crypto/Cargo.toml --release --locked --target "$target"
mkdir -p native/crypto/target/release
cp "native/crypto/target/$target/release/libletsassist_crypto.a" native/crypto/target/release/libletsassist_crypto.a
# Go 1.27.4+ rejects static archives containing LLVM/GCC LTO sections in #cgo LDFLAGS.
objcopy --remove-section=.llvmbc --remove-section=.llvmcmd --remove-section='.llvm.lto*' --remove-section='.gnu.lto_*' \
  native/crypto/target/release/libletsassist_crypto.a
