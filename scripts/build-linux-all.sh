#!/usr/bin/env bash
# Native build for Ubuntu 26.10 x86_64 or ARM64. Never cross-labels binaries.
set -euo pipefail
cd "$(dirname "$0")/.."
case $(uname -m) in x86_64|aarch64);; *) echo 'Unsupported native architecture' >&2;exit 1;;esac
out="$PWD/artifacts/linux-$(uname -m)"
mkdir -p "$out/bin" "$out/logs"
for component in crypto msquic netbird network settings video-dependencies video capture; do
  echo "Building Linux $component ($(uname -m))"
  if ! bash "scripts/build-linux-$component.sh" > "$out/logs/build-$component.log" 2>&1; then
    tail -80 "$out/logs/build-$component.log"
    exit 1
  fi
done
bash scripts/prepare-linux-source-vendors.sh > "$out/logs/source-vendors.log" 2>&1
bash scripts/build-linux-app.sh
