#!/usr/bin/env python3
"""Sign local bundles with a stable developer identity when configured.

Local configuration and keys live outside the repository. No trust settings or
privacy permissions are changed by this script. An explicit '-' selects ad hoc.
"""
import argparse
from contextlib import contextmanager
import fcntl
import json
import os
from pathlib import Path
import shlex
import stat
import subprocess

CONFIG = Path.home() / 'Library/Application Support/LetsAssistDevelopment/Signing/local-signing.json'


def private_file(path):
    path = Path(path)
    info = path.stat()
    if info.st_uid != os.getuid() or stat.S_IMODE(info.st_mode) & 0o077:
        raise RuntimeError(f'Local signing file must be owned by this user and mode 600: {path}')
    return path


def configuration():
    identity = os.environ.get('LETSASSIST_MACOS_SIGNING_IDENTITY')
    if identity:
        return {'identity': identity, 'keychain': os.environ.get('LETSASSIST_MACOS_SIGNING_KEYCHAIN')}
    if CONFIG.exists():
        config = json.loads(private_file(CONFIG).read_text())
        if not config.get('enabled', False):
            raise RuntimeError('Local signing identity is prepared but not enabled. Complete its setup before rebuilding.')
        return config
    return {'identity': '-'}


def prepare(config):
    identity = config['identity']
    if identity == '-':
        print('Signing: ad hoc (privacy consent may need renewal after rebuilding).')
        return ['--sign', '-']
    keychain = config.get('keychain')
    password_file = config.get('password_file')
    if password_file:
        if not keychain:
            raise RuntimeError('A password file requires an explicit development keychain')
        password = private_file(password_file).read_text().strip()
        result = subprocess.run(['security', 'unlock-keychain', '-p', password, keychain], capture_output=True)
        if result.returncode:
            raise RuntimeError('Could not unlock the dedicated development signing keychain')
    args = ['--sign', identity]
    if keychain:
        args += ['--keychain', keychain]
    result = subprocess.run(['security', 'find-identity', '-v', '-p', 'codesigning'] +
                            ([keychain] if keychain else []), capture_output=True, text=True, check=True)
    if identity.lower() not in result.stdout.lower():
        raise RuntimeError('Configured code signing identity is not valid or available')
    print('Signing: configured developer identity.')
    return args


@contextmanager
def signing_search_path(config):
    keychain = config.get('keychain')
    if not keychain or config['identity'] == '-':
        yield
        return
    with open(keychain + '.signing-lock', 'a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        def search_list():
            return shlex.split(subprocess.check_output(
                ['security', 'list-keychains', '-d', 'user'], text=True))
        original = search_list()
        added = keychain not in original
        try:
            if added:
                subprocess.run(['security', 'list-keychains', '-d', 'user', '-s',
                                *original, keychain], check=True)
            yield
        finally:
            if added:
                current = [entry for entry in search_list() if entry != keychain]
                subprocess.run(['security', 'list-keychains', '-d', 'user', '-s',
                                *current], check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('bundle', nargs='?', type=Path)
    parser.add_argument('--check', action='store_true')
    parser.add_argument('--distribution', action='store_true',
                        default=os.environ.get('LETSASSIST_MACOS_DISTRIBUTION_SIGNING') == '1',
                        help='Sign with Developer ID and a secure timestamp for notarization')
    parser.add_argument('--disk-image', action='store_true', help='Sign a distribution DMG')
    args = parser.parse_args()
    config = configuration()
    if args.distribution and not config['identity'].startswith('Developer ID Application: '):
        parser.error('Distribution signing requires a Developer ID Application identity')
    signing = prepare(config)
    if args.check:
        return
    if args.distribution:
        signing += ['--timestamp']
    if args.disk_image:
        if not args.distribution or not args.bundle or args.bundle.suffix != '.dmg' or not args.bundle.is_file():
            parser.error('An existing DMG and distribution signing are required')
        with signing_search_path(config):
            subprocess.run(['codesign', '--force', *signing, str(args.bundle)], check=True)
        return
    if not args.bundle or not (args.bundle / 'Contents/Info.plist').is_file():
        parser.error('An existing application bundle is required')
    with signing_search_path(config):
        subprocess.run(['xattr', '-cr', str(args.bundle)], check=False)
        for library in sorted((args.bundle / 'Contents/Frameworks').glob('*.dylib')):
            subprocess.run(['codesign', '--force', *signing, str(library)], check=True)
        runtime = ['--options', 'runtime'] if args.distribution else []
        subprocess.run(['codesign', '--force', *signing, *runtime, str(args.bundle)], check=True)
        subprocess.run(['codesign', '--verify', '--deep', '--strict', str(args.bundle)], check=True)


if __name__ == '__main__':
    try:
        main()
    except (RuntimeError, subprocess.CalledProcessError) as error:
        raise SystemExit(str(error))
