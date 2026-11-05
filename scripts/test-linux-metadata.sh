#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/artifacts/linux-$(uname -m)"
read -ra cflags <<< "$(pkg-config --cflags gio-unix-2.0 libpipewire-0.3 libei-1.0)"
read -ra libs <<< "$(pkg-config --libs gio-unix-2.0 libpipewire-0.3 libei-1.0)"
cc -g -O1 -fsanitize=address,undefined -Wall -Wextra -Werror -Wno-misleading-indentation \
 "${cflags[@]}" tests/LinuxDesktopMetadataTests.c "${libs[@]}" -pthread -o "$out/bin/LinuxDesktopMetadataTests"
"$out/bin/LinuxDesktopMetadataTests"
