#!/usr/bin/env python3
"""Verify the exact candidate archive without opening an application/session."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import subprocess
import tarfile
import tempfile

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / 'artifacts' / ('linux-' + platform.machine())

def digest(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream,'sha256').hexdigest()

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('archive', type=Path)
    args = parser.parse_args()
    package = args.archive.resolve()
    name = package.name.removesuffix('.tar.gz')
    review = OUT / 'review'
    review.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='package-audit-', dir=review) as temporary:
        temporary = Path(temporary)
        with tarfile.open(package) as archive:
            for member in archive.getmembers():
                if member.name.split('/')[0] != name or '/.git/' in member.name or member.name.endswith(('.key','.pem','.secret','.log')):
                    raise RuntimeError('Unexpected runtime payload: ' + member.name)
            archive.extractall(temporary, filter='data')
        bundle = temporary / name
        expected = set()
        for line in (bundle/'SHA256SUMS').read_text().splitlines():
            sha, relative = line.split('  ', 1)
            path = bundle / relative
            if not path.resolve().is_relative_to(bundle) or path.is_symlink() or digest(path) != sha:
                raise RuntimeError('Checksum mismatch: ' + relative)
            expected.add(relative)
        actual = {str(p.relative_to(bundle)) for p in bundle.rglob('*') if p.is_file() and not p.is_symlink()}
        if actual != expected.union({'SHA256SUMS'}):
            raise RuntimeError('The checksum manifest does not cover the exact regular-file payload')
        for path in bundle.rglob('*'):
            if path.is_symlink() and (path.parent != bundle/'bin' or path.resolve().parent != bundle/'bin' or not path.is_file()):
                raise RuntimeError('Invalid private library symlink')
        audit = json.loads((bundle/'runtime-audit.json').read_text())
        if len(audit['libraries']) != 6:
            raise RuntimeError(f'Unexpected ELF artifact count: {len(audit["libraries"])}')
        for item in audit['libraries']:
            if digest(bundle/'bin'/item['file']) != item['sha256']:
                raise RuntimeError('ELF audit does not describe the packaged bytes')
        subprocess.run(['python3', str(ROOT/'scripts/audit-linux-runtime.py'), '--application',
            '--bin-dir', str(bundle/'bin'), '--report', str(temporary/'audit.json')], check=True)
        subprocess.run([str(bundle/'letsassist'), '--check'], check=True)
        with tempfile.TemporaryDirectory(prefix='desktop-entry-', dir=temporary) as data:
            environment = dict(os.environ, XDG_DATA_HOME=data)
            subprocess.run(['python3', str(bundle/'install-desktop.py')], env=environment, check=True)
            subprocess.run(['python3', str(bundle/'install-desktop.py'), '--remove'], env=environment, check=True)
        with tarfile.open(next((bundle/'sources').glob('*.tar.gz'))) as source:
            names = set(source.getnames())
            for required in ('app/scripts/build-linux-source-snapshot.sh',
                             'app/scripts/audit-linux-package.py',
                             'app/cmd/letsassist/main.go',
                             'third-party/nv-codec-headers/include/ffnvcodec/nvEncodeAPI.h',
                             'third-party/nv-codec-headers/include/ffnvcodec/dynlink_cuviddec.h',
                             'third-party/go-vendor/modules.txt',
                             'third-party/proxy-vendor/modules.txt'):
                if required not in names:
                    raise RuntimeError('Corresponding source is missing ' + required)
            forbidden = ('app/.git/', 'app/artifacts/', 'app/native/crypto/target/', 'app/vendor/')
            if any(path.startswith(forbidden) or '/__pycache__/' in path for path in names):
                raise RuntimeError('Private/generated application files in the source archive')
        print('PASS candidate archive: exact checksums/ELF report, production Go+Fyne application, resolved dependencies, source envelope, runtime preflight and owned desktop entry')

if __name__ == '__main__':
    main()
