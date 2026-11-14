#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
project_root="$(cd "$(dirname "$0")/.." && pwd)"
out="$LETSASSIST_MACOS_ARTIFACTS/vault-runtime"
cache="/tmp/letsassist-swift-module-cache-$(id -u)"
mkdir -p "$out" "$cache"
"${LETSASSIST_SWIFTC:-$(xcrun -f swiftc)}" -sdk "$(xcrun --show-sdk-path)" -module-cache-path "$cache" -O -warnings-as-errors -target "$LETSASSIST_MACOS_ARCH-apple-macosx$MACOSX_DEPLOYMENT_TARGET" -emit-library \
  -module-name LetsAssistUserVault \
  -Xlinker -install_name -Xlinker @rpath/libletsassist_user_vault.dylib \
  "$project_root/native/macos/letsassist_user_vault.swift" \
  -o "$out/libletsassist_user_vault.dylib"
codesign --force --sign - "$out/libletsassist_user_vault.dylib"
