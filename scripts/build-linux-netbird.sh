#!/usr/bin/env bash
set -euo pipefail
[[ $(uname -s) == Linux ]] || exit 1
cd "$(dirname "$0")/.."
[[ -d artifacts/netbird-proxy-source ]] || python3 scripts/prepare-netbird-proxy.py
python3 - <<'PY'
from pathlib import Path
source=Path('native/netbird/proxy-overlay')
staged=Path('artifacts/netbird-proxy-source/util/letsassistproxy')
expected={p.name:p.read_bytes() for p in source.glob('*.go')}
actual={p.name:p.read_bytes() for p in staged.glob('*.go')}
if expected!=actual:
    raise SystemExit('NetBird staging is stale. Preserve the old staging copy and rerun prepare-netbird-proxy.py; never patch the module cache.')
PY
out="$PWD/artifacts/linux-$(uname -m)/bin"
mkdir -p "$out"
cd native/netbird
library=$(mktemp "$out/.libLetsAssistNetBird.XXXXXX.so")
CGO_ENABLED=1 go build -mod=readonly -buildmode=c-shared -o "$library" .
chmod 755 "$library"
mv -f "$library" "$out/libLetsAssistNetBird.so"
python3 - "$library" <<'PY_CLEAN'
from pathlib import Path
import sys
Path(sys.argv[1]).with_suffix('.h').unlink(missing_ok=True)
PY_CLEAN
readelf -d "$out/libLetsAssistNetBird.so"
