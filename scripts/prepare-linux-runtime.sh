#!/usr/bin/env bash
# Install only the owned development helper beside an already-built app.
set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/artifacts/linux-$(uname -m)/bin"
for library in libletsassist_crypto.so libmsquic.so libLetsAssistNetBird.so libletsassist_network.so libletsassist_settings.so libletsassist_video.so libletsassist_capture.so; do
  [[ -f "$out/$library" ]] || { echo "Missing Linux runtime: $library; run its build script" >&2; exit 1; }
done
install -m755 scripts/configure-linux-banner-rule.py "$out/configure-linux-banner-rule.py"

mkdir -p "$out/controls"
for image in src/gui/assets/controls/*.png; do install -m644 "$image" "$out/controls/"; done
