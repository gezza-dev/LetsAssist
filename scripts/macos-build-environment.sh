#!/usr/bin/env bash
# Compatibility line: keep source and object caches separate for each CPU.
[[ "$(uname -s)" == Darwin ]] || { echo 'macOS is required.' >&2; exit 1; }
export MACOSX_DEPLOYMENT_TARGET=13.0
export LETSASSIST_MACOS_ARCH="${LETSASSIST_MACOS_ARCH:-arm64}"
case "$LETSASSIST_MACOS_ARCH" in
  arm64|aarch64) export LETSASSIST_MACOS_ARCH=arm64; export LETSASSIST_MACOS_CPU=aarch64 LETSASSIST_MACOS_GOARCH=arm64 ;;
  x86_64) export LETSASSIST_MACOS_CPU=x86_64 LETSASSIST_MACOS_GOARCH=amd64 ;;
  *) echo 'Supported targets: arm64, x86_64' >&2; exit 1 ;;
esac
_la_artifacts_real="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/artifacts"
mkdir -p "$_la_artifacts_real"
if [[ "$_la_artifacts_real" == *" "* ]]; then
  _la_artifacts_link="/tmp/letsassist-macos-artifacts-$(id -u)"
  ln -sfn "$_la_artifacts_real" "$_la_artifacts_link"
  export LETSASSIST_MACOS_ARTIFACTS_ROOT="$_la_artifacts_link"
else
  export LETSASSIST_MACOS_ARTIFACTS_ROOT="$_la_artifacts_real"
fi
export LETSASSIST_MACOS_ARTIFACTS="$LETSASSIST_MACOS_ARTIFACTS_ROOT/macos-$LETSASSIST_MACOS_ARCH"
