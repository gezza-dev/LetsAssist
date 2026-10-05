#!/usr/bin/env bash
# Compatibility line: keep source and object caches separate for each CPU.
[[ "$(uname -s)" == Darwin ]] || { echo 'macOS is required.' >&2; exit 1; }
export MACOSX_DEPLOYMENT_TARGET=12.3
export LETSASSIST_MACOS_ARCH="${LETSASSIST_MACOS_ARCH:-arm64}"
case "$LETSASSIST_MACOS_ARCH" in
  arm64|aarch64) export LETSASSIST_MACOS_ARCH=arm64; export LETSASSIST_MACOS_CPU=aarch64 LETSASSIST_MACOS_GOARCH=arm64 LETSASSIST_MACOS_BUILD_MODE=ARM64 ;;
  x86_64) export LETSASSIST_MACOS_CPU=x86_64 LETSASSIST_MACOS_GOARCH=amd64 LETSASSIST_MACOS_BUILD_MODE=Intel ;;
  *) echo 'Supported targets: arm64, x86_64' >&2; exit 1 ;;
esac
export LETSASSIST_MACOS_ARTIFACTS="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/artifacts/macos-$LETSASSIST_MACOS_ARCH"
