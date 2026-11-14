#!/usr/bin/env bash
# Prepare native macOS CI build tools for Golang + Fyne + Rust staticlib + FFmpeg.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
cd "$(dirname "$0")/.."
[[ "$(uname -m)" == "$LETSASSIST_MACOS_ARCH" ]]

brew install nasm
for tool in cmake ninja pkg-config go rustup; do
  command -v "$tool" || { echo "Missing build tool: $tool" >&2; exit 1; }
done
go version
rustup target add "$LETSASSIST_MACOS_CPU-apple-darwin"
