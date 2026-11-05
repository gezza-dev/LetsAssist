#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/artifacts/linux-$(uname -m)"
mkdir -p "$out/bin"
source scripts/linux-test-bus.sh
read -ra cflags <<< "$(pkg-config --cflags gio-unix-2.0 libpipewire-0.3 libei-1.0)"
read -ra libs <<< "$(pkg-config --libs gio-unix-2.0 libpipewire-0.3 libei-1.0)"
flags=();[[ ${1:-} != --sanitize ]] || flags=(-fsanitize=address,undefined)
cc -g -O1 -Wall -Wextra -Werror -Wno-misleading-indentation "${flags[@]}" "${cflags[@]}" \
 tests/LinuxClipboardPortalTests.c "${libs[@]}" -pthread -o "$out/bin/LinuxClipboardPortalTests"
timeout 20 "$out/bin/LinuxClipboardPortalTests"
