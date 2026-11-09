#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/artifacts/linux-$(uname -m)"
lazarus="/usr/lib/lazarus/$(lazbuild --version)"
units="$(fpc -iTP)-$(fpc -iTO)"
mkdir -p "$out/units/app" "$out/bin" "$out/logs"
flags=(-B -gl -Fu"$lazarus/lcl/units/$units/qt5" -Fu"$lazarus/lcl/units/$units" -Fu"$lazarus/components/lazutils/lib/$units" -FU"$out/units/app" -FE"$out/bin")
for dir in common gui platform/linux platform/windows platform/netbird capture input protocol security session video transport/msquic; do flags+=(-Fu"src/$dir"); done
fpc "${flags[@]}" src/gui/LetsAssist.lpr >"$out/logs/linux-app-build.log" 2>&1
fpc "${flags[@]}" -dLETSASSIST_TEST_ACCESS tests/LinuxMainFormTests.lpr >"$out/logs/linux-main-form-test-build.log" 2>&1
fpc "${flags[@]}" -dLETSASSIST_TEST_ACCESS tests/LinuxGuiSessionProbe.lpr >"$out/logs/linux-gui-session-build.log" 2>&1
fpc "${flags[@]}" -dLETSASSIST_TEST_ACCESS tests/LinuxPointerFeedbackProbe.lpr >"$out/logs/linux-pointer-feedback-build.log" 2>&1
fpc "${flags[@]}" tests/LinuxGpuVideoFormTests.lpr >"$out/logs/linux-gpu-form-test-build.log" 2>&1
bash scripts/prepare-linux-runtime.sh

# Package only after every compiler/runtime preparation step succeeds.
if [[ ${LETSASSIST_SKIP_DEB:-0} != 1 ]]; then
  python3 scripts/package-linux-deb.py
fi
