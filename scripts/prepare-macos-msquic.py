#!/usr/bin/env python3
"""Prepare the pinned Darwin datapath; never edit the upstream checkout."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys

root = Path(__file__).resolve().parent.parent
source = Path(os.environ.get('LETSASSIST_MACOS_ARTIFACTS', str(root / 'artifacts/macos-arm64'))) / 'msquic-source'
diagnostics = sys.argv[1:] == ['--diagnostics']
if sys.argv[1:] not in ([], ['--diagnostics']):
    raise SystemExit('Usage: prepare-macos-msquic.py [--diagnostics]')
lock = json.loads((root / 'dependencies/msquic.lock.json').read_text())
# Source copies/build caches belong to this reviewed version. Do not silently
# mix another upstream revision into an existing adapted source directory.
if lock['commit'] != 'bf10e4a60dd03c471343623eccd35b4ea671937f':
    raise SystemExit('Review the Darwin EPIPE adaptation before upgrading MsQuic')
revision = subprocess.check_output(['git', '-C', str(source), 'rev-parse', 'HEAD'], text=True).strip()
if revision != lock['commit']:
    raise SystemExit('MsQuic checkout differs from dependencies/msquic.lock.json')
if subprocess.check_output(['git', '-C', str(source), 'status', '--porcelain', '--untracked-files=no']):
    raise SystemExit('MsQuic upstream checkout must be clean')
dest = source.parent / ('msquic-diagnostic-source' if diagnostics else 'msquic-macos-source')
if not dest.exists():
    shutil.copytree(source, dest, ignore=shutil.ignore_patterns('.git'))
relative = Path('src/platform/datapath_kqueue.c')
original = (source / relative).read_text()
anchor = '''            if (Status == ECONNREFUSED ||
                Status == EHOSTUNREACH ||
                Status == ENETUNREACH) {'''
replacement = '''            // Darwin may invalidate a connected UDP socket with EPIPE.
            // Reuse the existing unreachable path: the core accepts it only
            // during the initial handshake, never for an established session.
            if (Status == ECONNREFUSED ||
                Status == EHOSTUNREACH ||
                Status == ENETUNREACH ||
                Status == EPIPE) {'''
if original.count(anchor) != 1:
    raise SystemExit('Pinned Darwin sendmsg error handler changed; review required')
patched = original.replace(anchor, replacement)
if diagnostics:
    include = '#include <sys/sysctl.h>\n'
    if patched.count(include) != 1:
        raise SystemExit('Pinned Darwin include anchor changed')
    patched = patched.replace(include, include + '#include "letsassist_quic_diagnostics.h"\n')
    shutil.copy2(root / 'native/macos/letsassist_quic_diagnostics.h', dest / relative.parent)
target = dest / relative
if not target.exists() or target.read_text() != patched:
    target.write_text(patched)
print(dest)
