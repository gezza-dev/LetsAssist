#!/usr/bin/env python3
"""Package adaptive phases while preserving previously validated native runtimes."""
from pathlib import Path
import argparse
import hashlib
import importlib.util
import os
import shutil
import subprocess

repo = Path(__file__).resolve().parent.parent
os.chdir(repo)
base = Path.home() / 'Developer/Builds/LetsAssist-Universal'
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--revision', choices=('r1','r2'))
parser.add_argument('--phase', choices=(2,3,4), type=int, default=2)
args = parser.parse_args()
if args.revision == 'r2' and args.phase != 3:
    raise SystemExit('r2 is supported only for Phase 3')
suffix = '-' + args.revision if args.revision else ''
phase_name = 'adaptive-phase' + str(args.phase) + suffix
work = base / phase_name
delivery = Path.home() / ('Downloads/LetsAssist-0.6.0-' + phase_name)
if work.exists() or delivery.exists() or Path(str(delivery) + '.zip').exists():
    raise SystemExit(f'Phase {args.phase} output already exists: preserve it or choose a fresh destination')
spec = importlib.util.spec_from_file_location('sign', repo / 'scripts/sign-macos-bundle.py')
sign = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sign)
config = sign.configuration()
sign_args = sign.prepare(config)
for arch in ('arm64', 'x86_64'):
    baseline = ('adaptive-phase3' if args.revision else 'adaptive-phase2-r1') if args.phase == 3 else 'adaptive-phase1'
    if args.revision == 'r2':
        baseline = 'adaptive-phase3-r1'
    if args.phase == 4:
        baseline = 'adaptive-phase3-r2'
    original = base / f'{baseline}/macos-{arch}/LetsAssist.app'
    bundle = work / f'macos-{arch}/LetsAssist.app'
    exe = repo / f'artifacts/macos-{arch}/gui/LetsAssist'
    marker = (b'popupCursorTick:' if args.phase == 4 and args.revision else
              b'popupDismissed:' if args.phase == 4 else
              b'Initial refinement completion:' if args.revision == 'r2' else
              b'Initial video quality refinement:' if args.phase == 3 and args.revision else
              b'one step after two healthy idle samples' if args.phase == 3 else
              b'Video output capacity:' if args.revision else b'Video local encoder pacing:')
    if marker not in exe.read_bytes():
        raise SystemExit(f'Build the Phase {args.phase} GUI first: ' + arch)
    shutil.copytree(original, bundle)
    shutil.copy2(exe, bundle / 'Contents/MacOS/LetsAssist')
    libs = bundle / 'Contents/Frameworks'
    if args.phase == 3 and args.revision != 'r2':
        capture = libs / 'libletsassist_capture.dylib'
        shutil.copy2(repo / f'artifacts/macos-{arch}/capture-runtime/libletsassist_capture.dylib', capture)
        with sign.signing_search_path(config):
            subprocess.run(['codesign', '--force', *sign_args, str(capture)], check=True)
    for path in (original / 'Contents/Frameworks').glob('*.dylib'):
        if args.phase == 3 and args.revision != 'r2' and path.name == 'libletsassist_capture.dylib':
            continue
        if hashlib.sha256(path.read_bytes()).digest() != hashlib.sha256((libs / path.name).read_bytes()).digest():
            raise SystemExit('Validated runtime changed: ' + path.name)
    if (original / 'Contents/Info.plist').read_bytes() != (bundle / 'Contents/Info.plist').read_bytes():
        raise SystemExit('Validated metadata changed')
    with sign.signing_search_path(config):
        subprocess.run(['codesign', '--force', *sign_args, str(bundle)], check=True)
    subprocess.run(['codesign', '--verify', '--deep', '--strict', str(bundle)], check=True)
env = os.environ.copy()
env['LETSASSIST_UNIVERSAL_BUILD_ROOT'] = str(work)
env['LETSASSIST_UNIVERSAL_OUTPUT'] = str(work / 'universal')
subprocess.run(['bash', 'scripts/package-macos-universal.sh'], env=env, check=True)
delivery.mkdir()
subprocess.run(['ditto', str(work / 'universal/LetsAssist.app'), str(delivery / 'LetsAssist.app')], check=True)
shutil.copy2(repo / ('docs/macos-' + phase_name + '.md'), delivery / 'LEGGIMI.md')
subprocess.run(['ditto', '-c', '-k', '--sequesterRsrc', '--keepParent', str(delivery), str(delivery) + '.zip'], check=True)
print('Phase', args.phase, 'delivery prepared:', delivery)
