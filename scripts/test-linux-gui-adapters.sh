#!/usr/bin/env bash
# Real LCL owner-thread scheduling and loopback sessions; no desktop input.
set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/artifacts/linux-$(uname -m)"
bash scripts/build-linux-banner-probe.sh
"$out/bin/LinuxResolutionMenuTests"
"$out/bin/MacTransportPumpTests" "$out/bin"
"$out/bin/MacRemoteInputTests"
python3 - "$out" <<'PY'
import pathlib, subprocess, sys, tempfile
out = pathlib.Path(sys.argv[1])
with tempfile.TemporaryDirectory(prefix='input-session-', dir=out) as identity:
    subprocess.run([str(out/'bin/MacRemoteInputSessionTests'), str(out/'bin'),
        identity, '45994'], check=True, timeout=90)
subprocess.run([str(out/'bin/MacPublicDialTests'),
    str(out/'bin/libletsassist_crypto.so'), str(out/'bin/libLetsAssistNetBird.so')],
    check=True, timeout=90)
PY
