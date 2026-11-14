#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
project_root="$(cd "$(dirname "$0")/.." && pwd)"
cargo build --manifest-path "$project_root/native/crypto/Cargo.toml" \
  --release --locked --target "$LETSASSIST_MACOS_CPU-apple-darwin"
mkdir -p "$project_root/native/crypto/target/release" "$LETSASSIST_MACOS_ARTIFACTS/bin"
cp "$project_root/native/crypto/target/$LETSASSIST_MACOS_CPU-apple-darwin/release/libletsassist_crypto.a" \
  "$project_root/native/crypto/target/release/libletsassist_crypto.a"
cp "$project_root/native/crypto/target/$LETSASSIST_MACOS_CPU-apple-darwin/release/libletsassist_crypto.a" \
  "$LETSASSIST_MACOS_ARTIFACTS/bin/libletsassist_crypto.a"
