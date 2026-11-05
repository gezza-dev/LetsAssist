#!/usr/bin/env bash
set -euo pipefail
[[ $(uname -s) == Linux ]] || exit 1
cd "$(dirname "$0")/.."
out="$PWD/artifacts/linux-$(uname -m)/bin"
mkdir -p "$out"
cc -shared -fPIC -O2 -Wall -Wextra -Werror -fstack-protector-strong \
  -Wl,-z,relro,-z,now -Wl,-soname,libletsassist_network.so \
  native/linux/letsassist_network.c -o "$out/libletsassist_network.so"
