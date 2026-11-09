#!/usr/bin/env bash
# Snapshot the locked dependencies used by the native build for source packaging.
set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/artifacts/linux-$(uname -m)"
mkdir -p "$out"
[[ -d artifacts/netbird-proxy-source ]] || python3 scripts/prepare-netbird-proxy.py
cargo vendor --locked --manifest-path native/crypto/Cargo.toml "$out/crypto-vendor" > "$out/logs/cargo-vendor-config.txt"
(cd native/netbird && go mod vendor -o "$out/netbird-vendor")
