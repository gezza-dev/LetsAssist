#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
project_root="$(cd "$(dirname "$0")/.." && pwd)"
cargo build --manifest-path "$project_root/native/crypto/Cargo.toml" \
  --release --locked --target aarch64-apple-darwin
# Preserve the path already used by the shared loader and local test scripts.
mkdir -p "$project_root/native/crypto/target/release"
cp "$project_root/native/crypto/target/aarch64-apple-darwin/release/libletsassist_crypto.dylib" \
  "$project_root/native/crypto/target/release/libletsassist_crypto.dylib"
install_name_tool -id @rpath/libletsassist_crypto.dylib \
  "$project_root/native/crypto/target/release/libletsassist_crypto.dylib"
codesign --force --sign - "$project_root/native/crypto/target/release/libletsassist_crypto.dylib"
