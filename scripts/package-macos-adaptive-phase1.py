#!/usr/bin/env python3
"""Isolated Phase 1 bundle: new GUI, video shim and pinned FFmpeg codec only.
Preserve all other signed Phase 0 payloads and the previous test packages.
"""
from pathlib import Path
import hashlib
import importlib.util
import os
import shutil
import subprocess

repo = Path(__file__).resolve().parent.parent
os.chdir(repo)
base = Path.home() / 'Developer/Builds/LetsAssist-Universal'
work = base / 'adaptive-phase1'
delivery = Path.home() / 'Downloads/LetsAssist-0.6.0-adaptive-phase1'
if work.exists() or delivery.exists():
    raise SystemExit('Phase 1 output already exists: preserve it or choose a fresh destination')
spec = importlib.util.spec_from_file_location('sign', repo / 'scripts/sign-macos-bundle.py')
sign = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sign)
config = sign.configuration()
sign_args = sign.prepare(config)
changed = {'libletsassist_video.dylib', 'libavcodec.61.dylib'}
for arch in ('arm64', 'x86_64'):
    original = base / f'adaptive-phase0/macos-{arch}/LetsAssist.app'
    bundle = work / f'macos-{arch}/LetsAssist.app'
    exe = repo / f'artifacts/macos-{arch}/gui/LetsAssist'
    if b'VideoToolbox live output:' not in exe.read_bytes():
        raise SystemExit('Build the Phase 1 GUI first: ' + arch)
    shutil.copytree(original, bundle)
    shutil.copy2(exe, bundle / 'Contents/MacOS/LetsAssist')
    libs = bundle / 'Contents/Frameworks'
    for name in sorted(changed):
        shutil.copy2(repo / f'artifacts/macos-{arch}/video-runtime' / name, libs / name)
    # Compare before re-signing: capture, GPU/Metal, vault, network, utilities
    # and metadata remain identical to the Phase 0 test.
    for path in (original / 'Contents/Frameworks').glob('*.dylib'):
        if path.name not in changed:
            assert hashlib.sha256(path.read_bytes()).digest() == hashlib.sha256((libs / path.name).read_bytes()).digest()
    assert (original / 'Contents/Info.plist').read_bytes() == (bundle / 'Contents/Info.plist').read_bytes()
    with sign.signing_search_path(config):
        for path in [*(libs / name for name in sorted(changed)), bundle]:
            subprocess.run(['codesign', '--force', *sign_args, str(path)], check=True)
    subprocess.run(['codesign', '--verify', '--deep', '--strict', str(bundle)], check=True)
env = os.environ.copy()
env['LETSASSIST_UNIVERSAL_BUILD_ROOT'] = str(work)
env['LETSASSIST_UNIVERSAL_OUTPUT'] = str(work / 'universal')
subprocess.run(['bash', 'scripts/package-macos-universal.sh'], env=env, check=True)
delivery.mkdir()
subprocess.run(['ditto', str(work / 'universal/LetsAssist.app'), str(delivery / 'LetsAssist.app')], check=True)
shutil.copy2(repo / 'docs/macos-adaptive-phase1.md', delivery / 'LEGGIMI.md')
subprocess.run(['ditto', '-c', '-k', '--sequesterRsrc', '--keepParent', str(delivery), str(delivery) + '.zip'], check=True)
print('Phase 1 delivery prepared:', delivery)
