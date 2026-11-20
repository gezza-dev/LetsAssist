#!/usr/bin/env bash
# Development tools for Ubuntu x86_64/ARM64 builds (Golang + Fyne + Rust + Wayland/X11 + FFmpeg/VAAPI).
# Check by default. --install installs missing packages only; no OS upgrade.
set -euo pipefail
source /etc/os-release
[[ $ID == ubuntu && ( $(uname -m) == x86_64 || $(uname -m) == aarch64 ) ]] || {
  echo 'This bootstrap is validated for Ubuntu x86_64/ARM64' >&2; exit 1;
}
packages=(git ca-certificates curl tar xz-utils unzip zip python3 python3-venv dbus-daemon
  build-essential dpkg-dev clang cmake ninja-build pkg-config autoconf automake libtool perl nasm
  gdb binutils patchelf desktop-file-utils cargo rustc golang-go libssl-dev
  libgl1-mesa-dev libegl-dev libgles-dev libwayland-dev wayland-protocols libxkbcommon-dev
  libx11-dev libxext-dev libxfixes-dev libxtst-dev libxrandr-dev libxrender-dev libxcursor-dev libxinerama-dev libxi-dev libxxf86vm-dev
  libglib2.0-dev libpango1.0-dev libpipewire-0.3-dev libei-dev libsecret-1-dev libdrm-dev libva-dev
  python3-gi libduktape207 gsettings-desktop-schemas qdbus-qt6 libkf6config-bin)
missing=()
for package in "${packages[@]}"; do
  status=$(dpkg-query -W -f='${Status}' "$package" 2>/dev/null || true)
  [[ $status == 'install ok installed' ]] || missing+=("$package")
done
if ((${#missing[@]})); then
  printf 'Missing development packages: %s\n' "${missing[*]}"
  if [[ ${1:-} != --install ]]; then exit 2; fi
  if [[ $(id -u) == 0 ]]; then
    apt-get install -y --no-install-recommends "${missing[@]}"
  else
    pkexec /usr/bin/apt-get install -y --no-install-recommends "${missing[@]}"
  fi
fi
rustc -vV
cargo --version
go version
pkg-config --modversion libsecret-1 libpipewire-0.3 libei-1.0 libva x11 xfixes xtst xrandr xrender xi pangocairo cairo-xlib
