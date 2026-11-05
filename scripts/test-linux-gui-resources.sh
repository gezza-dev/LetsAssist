#!/usr/bin/env bash
# Original resources only; application event handlers are not run by this fixture.
set -euo pipefail
[[ $(uname -s) == Linux ]] || exit 1
cd "$(dirname "$0")/.."
out="$PWD/artifacts/linux-$(uname -m)"
lazarus="/usr/lib/lazarus/$(lazbuild --version)"
units="$(fpc -iTP)-$(fpc -iTO)"
mkdir -p "$out/units/gui-resources" "$out/gui-resources" "$out/logs"
fpc -B -gl -Fu"$lazarus/lcl/units/$units/qt5" -Fu"$lazarus/lcl/units/$units" \
  -Fu"$lazarus/components/lazutils/lib/$units" -FU"$out/units/gui-resources" \
  -FE"$out/bin" tests/LinuxFormResourcesTests.lpr >"$out/logs/gui-resources-build.log" 2>&1
"$out/bin/LinuxFormResourcesTests" "$out/gui-resources"
