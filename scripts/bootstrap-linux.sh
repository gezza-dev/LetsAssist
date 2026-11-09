#!/usr/bin/env bash
# Development tools for the Ubuntu release actually used for this port.
# Check by default. --install installs missing packages only; no OS upgrade.
set -euo pipefail
source /etc/os-release
[[ $ID == ubuntu && $VERSION_ID == 26.10 && ( $(uname -m) == x86_64 || $(uname -m) == aarch64 ) ]] || {
  echo 'This bootstrap is validated only for Ubuntu 26.10 x86_64/ARM64' >&2; exit 1;
}
packages=(git ca-certificates curl tar xz-utils unzip zip python3 python3-venv dbus-daemon
  build-essential dpkg-dev clang cmake ninja-build pkg-config autoconf automake libtool perl nasm
  gdb binutils patchelf desktop-file-utils fp-compiler fpc-source fp-units-base
  fp-units-fcl fp-units-net fp-units-misc lazarus-ide-qt5 lazarus-src lcl-qt5
  lcl-units lcl-utils libqt5pas-dev qtbase5-dev qtwayland5 cargo rustc golang-go libssl-dev
  libglib2.0-dev libpipewire-0.3-dev libei-dev libsecret-1-dev libdrm-dev libva-dev libegl-dev libgles-dev python3-gi libduktape207 gsettings-desktop-schemas qdbus-qt6 libkf6config-bin)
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
fpc -iV
lazbuild --version
rustc -vV
cargo --version
go version
pkg-config --modversion libsecret-1 libpipewire-0.3 libei-1.0 libva
# GPU drivers are deliberately separate from this development bootstrap.
# The test machine uses Ubuntu's free intel-media-va-driver, never a non-free driver.
