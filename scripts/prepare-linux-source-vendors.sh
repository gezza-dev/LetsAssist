#!/usr/bin/env bash
# Snapshot the locked dependencies used by the native build for source packaging.
set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/artifacts/linux-$(uname -m)"
mkdir -p "$out/logs"
cargo vendor --locked --manifest-path native/crypto/Cargo.toml "$out/crypto-vendor" > "$out/logs/cargo-vendor-config.txt"
# Go skips underscore-prefixed directories when expanding ./... for tests.
GOWORK=off go mod vendor -o "$out/_go-vendor"
(cd pkg/proxy && GOWORK=off go mod vendor -o "$out/_proxy-vendor")
