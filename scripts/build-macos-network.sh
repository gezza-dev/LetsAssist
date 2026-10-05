#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
project_root="$(cd "$(dirname "$0")/.." && pwd)"
out="$LETSASSIST_MACOS_ARTIFACTS/network-runtime"
mkdir -p "$out"
"$project_root/scripts/build-macos-user-vault.sh"
clang -dynamiclib -arch "$LETSASSIST_MACOS_ARCH" -O2 -Wall -Wextra -Werror \
  -framework Security -framework CoreFoundation \
  -L"$LETSASSIST_MACOS_ARTIFACTS/vault-runtime" -lletsassist_user_vault \
  -Wl,-rpath,@loader_path -Wl,-rpath,@loader_path/../vault-runtime \
  -install_name @rpath/libletsassist_network.dylib \
  "$project_root/native/macos/letsassist_network.c" -o "$out/libletsassist_network.dylib"
codesign --force --sign - "$out/libletsassist_network.dylib"
