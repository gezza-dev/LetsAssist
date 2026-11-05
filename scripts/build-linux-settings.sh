#!/usr/bin/env bash
set -euo pipefail
[[ $(uname -s) == Linux ]] || exit 1
cd "$(dirname "$0")/.."
out="$PWD/artifacts/linux-$(uname -m)/bin"
mkdir -p "$out"
read -ra cflags <<< "$(pkg-config --cflags libsecret-1)"
read -ra libs <<< "$(pkg-config --libs libsecret-1)"
cc -shared -fPIC -O2 -Wall -Wextra -Werror -fstack-protector-strong \
  -Wl,-z,relro,-z,now -Wl,-soname,libletsassist_settings.so \
  "${cflags[@]}" native/linux/letsassist_settings.c "${libs[@]}" \
  -o "$out/libletsassist_settings.so"
