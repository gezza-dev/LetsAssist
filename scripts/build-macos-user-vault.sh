#!/usr/bin/env bash
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
out="$project_root/artifacts/macos-arm64/vault-runtime"
mkdir -p "$out"
xcrun swiftc -O -warnings-as-errors -target arm64-apple-macosx14.0 -emit-library \
  -module-name LetsAssistUserVault \
  -Xlinker -install_name -Xlinker @rpath/libletsassist_user_vault.dylib \
  "$project_root/native/macos/letsassist_user_vault.swift" \
  -o "$out/libletsassist_user_vault.dylib"
codesign --force --sign - "$out/libletsassist_user_vault.dylib"
