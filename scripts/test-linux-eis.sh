#!/usr/bin/env bash
# Isolated EIS fixture. It never connects to the desktop compositor.
set -euo pipefail
[[ $(uname -s) == Linux ]] || exit 1
cd "$(dirname "$0")/.."
out="$PWD/artifacts/linux-$(uname -m)"
mkdir -p "$out/eis-dev" "$out/bin"
extra=()
if pkg-config --exists libeis-1.0; then
  read -ra extra <<< "$(pkg-config --cflags libeis-1.0)"
else
  version=$(dpkg-query -W -f='${Version}' libeis1)
  architecture=$(dpkg --print-architecture)
  (
    cd "$out/eis-dev"
    [[ -f libeis-dev_${version}_${architecture}.deb ]] || apt-get download "libeis-dev=$version"
    dpkg-deb -x "libeis-dev_${version}_${architecture}.deb" root
  )
  extra=(-I"$out/eis-dev/root/usr/include/libei-1.0")
fi
read -ra cflags <<< "$(pkg-config --cflags gio-unix-2.0 libpipewire-0.3 libei-1.0)"
read -ra libs <<< "$(pkg-config --libs gio-unix-2.0 libpipewire-0.3 libei-1.0)"
sanitizers=();[[ ${1:-} != --sanitize ]] || sanitizers=(-fsanitize=address,undefined)
cc -O1 -g -Wall -Wextra -Werror -Wno-misleading-indentation "${extra[@]}" "${cflags[@]}" \
  "${sanitizers[@]}" tests/LinuxEISInputTests.c "${libs[@]}" -l:libeis.so.1 -pthread -lm \
  -o "$out/bin/LinuxEISInputTests"
timeout 15 "$out/bin/LinuxEISInputTests"
