#!/usr/bin/env python3
"""Install the approved application icon before bundle signing (also for Lazarus)."""
import hashlib
import json
import plistlib
import sys
from pathlib import Path

root = Path(__file__).resolve().parent.parent
assets = root / 'src/gui/assets/app-icon'
manifest = json.loads((assets / 'native-icons.json').read_text())
if hashlib.sha256((assets / 'letsassist.svg').read_bytes()).hexdigest() != manifest['source_sha256']:
    raise SystemExit('Icon master changed: regenerate the approved native icon assets.')
for relative, expected in manifest['files_sha256'].items():
    if hashlib.sha256((root / relative).read_bytes()).hexdigest() != expected:
        raise SystemExit('Native icon changed: regenerate the approved native icon assets.')
contents = Path(sys.argv[1]) / 'Contents'
info_path = contents / 'Info.plist'
info = plistlib.loads(info_path.read_bytes())
resources = contents / 'Resources'
resources.mkdir(exist_ok=True)
(resources / 'LetsAssist.icns').write_bytes((assets / 'LetsAssist.icns').read_bytes())
info['CFBundleIconFile'] = 'LetsAssist.icns'
info_path.write_bytes(plistlib.dumps(info))
