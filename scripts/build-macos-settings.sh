#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
project_root="$(cd "$(dirname "$0")/.." && pwd)"
out="$project_root/artifacts/macos-arm64/settings-runtime"
mkdir -p "$out"
"$project_root/scripts/build-macos-user-vault.sh"
clang -dynamiclib -arch arm64 -O2 -Wall -Wextra -Werror \
  -framework Security -framework CoreFoundation \
  -L"$project_root/artifacts/macos-arm64/vault-runtime" -lletsassist_user_vault \
  -Wl,-rpath,@loader_path -Wl,-rpath,@loader_path/../vault-runtime \
  -install_name @rpath/libletsassist_settings.dylib \
  "$project_root/native/macos/letsassist_settings.c" -o "$out/libletsassist_settings.dylib"
codesign --force --sign - "$out/libletsassist_settings.dylib"
