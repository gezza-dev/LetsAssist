#!/usr/bin/env bash
# Offscreen Qt/filesystem fixtures, no real desktop input or portal consent.
set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/artifacts/linux-$(uname -m)"
bash scripts/build-linux-banner-probe.sh
python3 - "$out" <<'PY'
import os
from pathlib import Path
import subprocess
import sys
import tempfile
out=Path(sys.argv[1])
# These desktop-command fixtures model KScreen/Plasma, independent of the host.
environment=dict(os.environ,QT_QPA_PLATFORM='offscreen',XDG_CURRENT_DESKTOP='KDE')
for name in ('LinuxDisplayModesTests','LinuxLocalClipboardTests','LinuxProcessMetricsTests','LinuxFileTransferTests'):
    subprocess.run([str(out/'bin'/name)],env=environment,check=True,timeout=90)
with tempfile.TemporaryDirectory(prefix='wallpaper-fixture-',dir=out) as state, tempfile.TemporaryDirectory(prefix='wallpaper-runtime-',dir=out) as runtime:
    subprocess.run([str(out/'bin/LinuxWallpaperTests'),state],env=dict(environment,XDG_RUNTIME_DIR=runtime),check=True,timeout=20)
with tempfile.TemporaryDirectory(prefix='file-channel-',dir=out) as identity:
    subprocess.run([str(out/'bin/MacFileChannelTests'),str(out/'bin'),identity,'45989'],env=environment,check=True,timeout=90)
PY
