#!/usr/bin/env bash
# Install only the owned development helper beside an already-built app.
set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/artifacts/linux-$(uname -m)/bin"
for library in libletsassist_crypto.so libmsquic.so libLetsAssistNetBird.so libletsassist_network.so libletsassist_settings.so libletsassist_video.so libletsassist_capture.so; do
  [[ -f "$out/$library" ]] || { echo "Missing Linux runtime: $library; run its build script" >&2; exit 1; }
done
install -m755 scripts/configure-linux-banner-rule.py "$out/configure-linux-banner-rule.py"
install -m755 scripts/linux/setup-linux-receiver.py "$out/setup-linux-receiver.py"

mkdir -p "$out/controls"
for image in src/gui/assets/controls/*.png; do install -m644 "$image" "$out/controls/"; done

install -m644 src/gui/LetsAssist.ico "$out/LetsAssist.ico"

# The development runtime can also own a normal user desktop entry.
runtime="$(dirname "$out")"
for helper in letsassist check-runtime.py install-desktop.py linux_arch.py; do
  install -m755 "scripts/linux/$helper" "$runtime/$helper"
done
install -m644 src/gui/assets/app-icon/letsassist.svg "$runtime/letsassist.svg"
mkdir -p "$runtime/icons"
for image in src/gui/assets/app-icon/linux/*.png; do install -m644 "$image" "$runtime/icons/"; done

python3 "$runtime/install-desktop.py" --launcher-only

install -m644 scripts/linux/letsassist-pac.py "$out/letsassist-pac.py"
install -m644 native/linux/pac/pacutils.js "$out/pacutils.js"

install -m644 scripts/linux/letsassist-gnome.py "$out/letsassist-gnome.py"
