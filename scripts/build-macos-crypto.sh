#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
project_root="$(cd "$(dirname "$0")/.." && pwd)"
cargo build --manifest-path "$project_root/native/crypto/Cargo.toml" \
  --release --locked --target "$LETSASSIST_MACOS_CPU-apple-darwin"
mkdir -p "$project_root/native/crypto/target/release" "$LETSASSIST_MACOS_ARTIFACTS/bin"

# Go 1.27.4+ rejects static archives containing __LLVM,__bitcode sections (from
# Rust compiler_builtins) in #cgo LDFLAGS. Relocatable ld -r strips __LLVM
# metadata while preserving all native symbols for the target macOS floor.
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
raw_archive="$project_root/native/crypto/target/$LETSASSIST_MACOS_CPU-apple-darwin/release/libletsassist_crypto.a"
ld -r -arch "$LETSASSIST_MACOS_ARCH" -platform_version macos 13.0 13.0 \
  -all_load "$raw_archive" -o "$stage/letsassist_crypto.o"
ar rcs "$stage/libletsassist_crypto.a" "$stage/letsassist_crypto.o"

cp "$stage/libletsassist_crypto.a" "$project_root/native/crypto/target/release/libletsassist_crypto.a"
cp "$stage/libletsassist_crypto.a" "$LETSASSIST_MACOS_ARTIFACTS/bin/libletsassist_crypto.a"
