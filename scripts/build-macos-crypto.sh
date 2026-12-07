#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
project_root="$(cd "$(dirname "$0")/.." && pwd)"
cargo build --manifest-path "$project_root/native/crypto/Cargo.toml" \
  --release --locked --target "$LETSASSIST_MACOS_CPU-apple-darwin"
mkdir -p "$project_root/native/crypto/target/release" "$LETSASSIST_MACOS_ARTIFACTS/bin"

# Go 1.27.4+ rejects static archives containing __LLVM,__bitcode sections (from
# Rust compiler_builtins) in #cgo LDFLAGS. Strip __LLVM sections directly from
# every archive member using rust-objcopy (with ld -r fallback) so this works
# consistently across all Xcode/ld versions.
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
raw_archive="$project_root/native/crypto/target/$LETSASSIST_MACOS_CPU-apple-darwin/release/libletsassist_crypto.a"
cp "$raw_archive" "$stage/libletsassist_crypto.a"

sysroot="$(rustc --print sysroot)"
host_triple="$(rustc -vV | awk '/^host:/{print $2}')"
rust_objcopy="$sysroot/lib/rustlib/$host_triple/bin/rust-objcopy"
if [[ -x "$rust_objcopy" ]]; then
  DYLD_LIBRARY_PATH="$sysroot/lib${DYLD_LIBRARY_PATH:+:$DYLD_LIBRARY_PATH}" \
    "$rust_objcopy" --remove-section=__LLVM,__bitcode --remove-section=__LLVM,__cmdline \
    "$stage/libletsassist_crypto.a"
  ranlib "$stage/libletsassist_crypto.a"
else
  ld -r -arch "$LETSASSIST_MACOS_ARCH" -platform_version macos 13.0 13.0 \
    -all_load "$raw_archive" -o "$stage/letsassist_crypto.o"
  rm -f "$stage/libletsassist_crypto.a"
  ar rcs "$stage/libletsassist_crypto.a" "$stage/letsassist_crypto.o"
fi
if otool -l "$stage/libletsassist_crypto.a" | grep -q "__LLVM"; then
  echo "ERROR: __LLVM bitcode section still present in libletsassist_crypto.a" >&2
  exit 1
fi

cp "$stage/libletsassist_crypto.a" "$project_root/native/crypto/target/release/libletsassist_crypto.a"
cp "$stage/libletsassist_crypto.a" "$LETSASSIST_MACOS_ARTIFACTS/bin/libletsassist_crypto.a"
