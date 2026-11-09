#!/usr/bin/env python3
"""Audit the private native runtime. Does not certify a complete application."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent/'linux'))
from linux_arch import architecture

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / 'artifacts' / ('linux-' + platform.machine())
BIN = OUT / 'bin'


def run(*args):
    return subprocess.check_output(args, text=True, env={
        k: v for k, v in os.environ.items() if k not in ('LD_LIBRARY_PATH', 'LD_PRELOAD')})


def main():
    global BIN
    parser = argparse.ArgumentParser()
    parser.add_argument('--application', action='store_true')
    parser.add_argument('--bin-dir', type=Path, default=BIN)
    parser.add_argument('--report', type=Path, default=OUT/'runtime-audit.json')
    args = parser.parse_args()
    BIN = args.bin_dir.resolve()
    results = []
    targets = {p.resolve() for p in BIN.glob('*.so*') if p.is_file()}
    if args.application:
        if not (BIN/'LetsAssist').is_file():
            raise RuntimeError('The Linux application has not been built')
        targets.add((BIN/'LetsAssist').resolve())
    for library in sorted(targets):
        if library.parent != BIN:
            raise RuntimeError('Runtime symlink escapes the private library directory')
        header = run('readelf', '-h', str(library))
        if 'ELF64' not in header or architecture()['elf'] not in header:
            raise RuntimeError(f'Unexpected runtime architecture: {library.name}')
        dynamic = run('readelf', '-d', str(library))
        needed = re.findall(r'\(NEEDED\).*?\[(.*?)\]', dynamic)
        paths = re.findall(r'\((?:RPATH|RUNPATH)\).*?\[(.*?)\]', dynamic)
        for group in paths:
            for entry in group.split(':'):
                if entry != '$ORIGIN' and not entry.startswith('$ORIGIN/'):
                    raise RuntimeError(f'Non-relative runtime search path: {library.name}')
        dependencies = run('ldd', str(library))
        if 'not found' in dependencies:
            raise RuntimeError(f'Unresolved dependency: {library.name}')
        # ldd prints unquoted absolute paths, which may contain spaces in a
        # portable bundle location. The trailing address delimits the path.
        for dependency in re.findall(r'=>\s+(.+?)\s+\(0x[0-9a-fA-F]+\)', dependencies):
            path = Path(dependency)
            if path.is_absolute() and not (
                path.is_relative_to(BIN) or path.is_relative_to('/lib') or path.is_relative_to('/usr/lib')):
                raise RuntimeError(f'Development-path dependency: {library.name}')
        versions = set(re.findall(r'Name: GLIBC_([0-9.]+)', run('readelf', '--version-info', str(library))))
        results.append({'file': library.name, 'sha256': hashlib.sha256(library.read_bytes()).hexdigest(),
            'needed': needed, 'runpath': paths,
            'glibcSymbolMaximum': max(versions, key=lambda s: tuple(map(int, s.split('.')))) if versions else None})
    if not results:
        raise RuntimeError('No Linux native runtime libraries found')
    report = {'scope': ('private runtime and application ELF dependencies' if args.application else 'private native libraries') + '; functional parity and deployment minimum not certified',
        'architecture': platform.machine(), 'hostLibc': platform.libc_ver(), 'libraries': results}
    destination = args.report.resolve()
    destination.write_text(json.dumps(report, indent=2) + '\n')
    print(f'PASS ELF audit: {len(results)} ELF artifacts; {destination}')


if __name__ == '__main__':
    try:
        main()
    except (RuntimeError, subprocess.CalledProcessError) as error:
        print(error, file=sys.stderr)
        raise SystemExit(1)
