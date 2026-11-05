#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/artifacts/linux-$(uname -m)"
mkdir -p "$out/bin"
source scripts/linux-test-bus.sh
read -ra cflags <<< "$(pkg-config --cflags libsecret-1)"
read -ra libs <<< "$(pkg-config --libs libsecret-1)"
flags=();[[ ${1:-} != --sanitize ]] || flags=(-fsanitize=address,undefined)
cc -g -O1 -Wall -Wextra -Werror "${flags[@]}" "${cflags[@]}" \
  tests/LinuxSecretServiceTests.c "${libs[@]}" -pthread -o "$out/bin/LinuxSecretServiceTests"
timeout 20 "$out/bin/LinuxSecretServiceTests"
