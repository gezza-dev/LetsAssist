#!/usr/bin/env bash
# Native routing fixture only: no TCC requests, Settings launch or user secrets.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
cd "$(dirname "$0")/.."
out="$LETSASSIST_MACOS_ARTIFACTS/permission-routing-tests"
mkdir -p "$out/units"
clang -arch "$LETSASSIST_MACOS_ARCH" -mmacosx-version-min=12.3 \
 -Wall -Wextra -Werror tests/MacFullDiskAccessTests.c -o "$out/MacFullDiskAccessTests"
"$out/MacFullDiskAccessTests"
clang -dynamiclib -arch "$LETSASSIST_MACOS_ARCH" -mmacosx-version-min=12.3 \
 -Wall -Wextra -Werror tests/MacPermissionAccessFixture.c \
 -o "$out/libpermissionfixture.dylib"
fpc -B -P"$LETSASSIST_MACOS_CPU" -Tdarwin -WM12.3 \
 -k-no_fixup_chains -k-no_objc_relative_method_lists \
 -Fusrc/common -Fusrc/capture -Fusrc/input -Fusrc/video -Fusrc/platform/macos \
 -FU"$out/units" -o"$out/MacPermissionRoutingTests" \
 tests/MacPermissionRoutingTests.lpr > "$out/build.log" 2>&1
"$out/MacPermissionRoutingTests" "$out/libpermissionfixture.dylib"
