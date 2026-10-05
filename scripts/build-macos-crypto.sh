#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
project_root="$(cd "$(dirname "$0")/.." && pwd)"
cargo build --manifest-path "$project_root/native/crypto/Cargo.toml" \
  --release --locked --target "$LETSASSIST_MACOS_CPU-apple-darwin"
# Preserve the path already used by the shared loader and local test scripts.
mkdir -p "$LETSASSIST_MACOS_ARTIFACTS/bin"
cp "$project_root/native/crypto/target/$LETSASSIST_MACOS_CPU-apple-darwin/release/libletsassist_crypto.dylib" \
  "$LETSASSIST_MACOS_ARTIFACTS/bin/libletsassist_crypto.dylib"
install_name_tool -id @rpath/libletsassist_crypto.dylib \
  "$LETSASSIST_MACOS_ARTIFACTS/bin/libletsassist_crypto.dylib"
codesign --force --sign - "$LETSASSIST_MACOS_ARTIFACTS/bin/libletsassist_crypto.dylib"
