#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/artifacts/linux-$(uname -m)"
lazarus="/usr/lib/lazarus/$(lazbuild --version)"
units="$(fpc -iTP)-$(fpc -iTO)"
mkdir -p "$out/units/banner-probe" "$out/bin" "$out/logs"
flags=(-B -gl -Fu"$lazarus/lcl/units/$units/qt5" -Fu"$lazarus/lcl/units/$units" -Fu"$lazarus/components/lazutils/lib/$units" -FU"$out/units/banner-probe" -FE"$out/bin")
for dir in platform/linux platform/macos platform/netbird capture video input common gui session protocol security transport/msquic; do flags+=(-Fu"src/$dir"); done
for test in LinuxBannerDesktopProbe MacTransportPumpTests MacRemoteInputTests MacRemoteInputSessionTests MacPublicDialTests LinuxResolutionMenuTests LinuxRemoteViewerTests LinuxLocalClipboardTests LinuxClipboardDesktopProbe LinuxInputDesktopProbe MacFileChannelTests LinuxProcessMetricsTests; do
  fpc "${flags[@]}" "tests/$test.lpr" >"$out/logs/$test-build.log" 2>&1
done
fpc "${flags[@]}" -dLETSASSIST_TEST_ACCESS tests/LinuxDisplayModesTests.lpr >"$out/logs/LinuxDisplayModesTests-build.log" 2>&1
fpc "${flags[@]}" -dLETSASSIST_TEST_ACCESS tests/LinuxWallpaperTests.lpr >"$out/logs/LinuxWallpaperTests-build.log" 2>&1

fpc "${flags[@]}" -dLETSASSIST_TEST_ACCESS tests/LinuxFileTransferTests.lpr >"$out/logs/LinuxFileTransferTests-build.log" 2>&1

fpc "${flags[@]}" -dLETSASSIST_TEST_ACCESS tests/LinuxThemeTests.lpr >"$out/logs/LinuxThemeTests-build.log" 2>&1
