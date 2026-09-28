#!/usr/bin/env python3
"""Read-only validation of a local ARM64 app, its dependency closure and payload."""
import argparse
import plistlib
import re
import subprocess
from pathlib import Path


def output(*args):
    return subprocess.check_output(args, text=True, stderr=subprocess.STDOUT)


def require(value, message):
    if not value:
        raise SystemExit(message)


def version(text):
    parts = tuple(map(int, text.split('.')))
    return (parts + (0, 0, 0))[:3]


def audit(bundle):
    bundle = bundle.resolve()
    contents = bundle / 'Contents'
    info = plistlib.loads((contents / 'Info.plist').read_bytes())
    executable = contents / 'MacOS' / info['CFBundleExecutable']
    libraries = sorted((contents / 'Frameworks').glob('*.dylib'))
    expected = {
        'libLetsAssistNetBird.dylib', 'libmsquic.dylib',
        'libletsassist_crypto.dylib', 'libletsassist_capture.dylib',
        'libletsassist_http.dylib', 'libletsassist_network.dylib',
        'libletsassist_settings.dylib', 'libletsassist_user_vault.dylib',
        'libletsassist_video.dylib',
    }
    names = {p.name for p in libraries}
    require(expected <= names, 'Missing dynamically loaded runtime library')
    for name in names - expected:
        require(re.fullmatch(r'lib(?:avcodec|avutil|swscale)\.\d+\.dylib', name),
                'Unexpected runtime: ' + name)
    for stem in ('avcodec', 'avutil', 'swscale'):
        require(sum(n.startswith('lib' + stem + '.') for n in names) == 1,
                'Missing or stale FFmpeg runtime: ' + stem)
    allowed = {executable, contents / 'Info.plist', *libraries}
    for path in bundle.rglob('*'):
        require(not path.is_symlink(), 'Unexpected bundle symlink: ' + str(path))
        if not path.is_file():
            continue
        relative = path.relative_to(contents)
        require(path in allowed or relative.parts[0] == '_CodeSignature',
                'Unexpected bundle payload (sources, logs and credentials must stay outside): ' + str(relative))
    minimum = (0, 0, 0)
    for binary in [executable, *libraries]:
        require(output('lipo', '-archs', str(binary)).strip() == 'arm64',
                'Unexpected architecture: ' + binary.name)
        commands = output('otool', '-l', str(binary))
        targets = re.findall(r'\bminos\s+([\d.]+)', commands)
        targets += re.findall(r'cmd LC_VERSION_MIN_MACOSX\s+cmdsize \d+\s+version ([\d.]+)', commands)
        require(bool(targets), 'Missing deployment target: ' + binary.name)
        minimum = max(minimum, *(version(target) for target in targets))
        for line in output('otool', '-L', str(binary)).splitlines()[1:]:
            dependency = line.strip().split(' (', 1)[0]
            if dependency.startswith(('/usr/lib/', '/System/Library/')):
                continue
            if dependency.startswith('@loader_path/'):
                resolved = binary.parent / dependency.removeprefix('@loader_path/')
            elif dependency.startswith('@executable_path/'):
                resolved = executable.parent / dependency.removeprefix('@executable_path/')
            elif dependency.startswith('@rpath/'):
                resolved = contents / 'Frameworks' / dependency.removeprefix('@rpath/')
            else:
                raise SystemExit('External non-system dependency: ' + dependency)
            require(resolved.resolve() in allowed and resolved.is_file(),
                    'Unresolved bundle dependency: ' + dependency)
        if binary in libraries:
            exports = output('nm', '-gU', str(binary))
            require('_la_test_' not in exports, 'Test-only exports in runtime: ' + binary.name)
    require(version(info['LSMinimumSystemVersion']) >= minimum,
            'Info.plist claims an OS older than the native runtimes support')
    require(info.get('NSHighResolutionCapable') is True, 'Retina support missing')
    output('codesign', '--verify', '--deep', '--strict', str(bundle))
    print('PASS ARM64 runtime closure, payload allowlist, no test exports, Retina and strict signature')
    print('Version: ' + info['CFBundleShortVersionString'])
    print('Bundle identity: ' + info['CFBundleIdentifier'])
    print('Actual minimum macOS: ' + info['LSMinimumSystemVersion'])
    print('Runtime libraries: ' + str(len(libraries)))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('bundle', type=Path)
    audit(parser.parse_args().bundle)
