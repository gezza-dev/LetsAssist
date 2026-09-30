#!/usr/bin/env bash
# Shared policy for native builds, including builds made on a newer macOS/SDK.
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || {
  echo 'Native Apple Silicon macOS is required.' >&2; exit 1;
}
export MACOSX_DEPLOYMENT_TARGET=26.0
