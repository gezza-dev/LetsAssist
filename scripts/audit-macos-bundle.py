#!/usr/bin/env python3
"""Read-only validation of a local native macOS Go+Fyne app, its dependency closure and payload."""
import argparse
import os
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

def check_deployment(binary, ceiling='13.0'):
    architectures = set(output('lipo', '-archs', str(binary)).split())
    target = os.environ.get('LETSASSIST_MACOS_ARCH', 'arm64')
    expected = {'arm64', 'x86_64'} if target == 'universal' else {target}
    require(architectures == expected, 'Unexpected architecture: ' + binary.name)
    commands = output('otool', '-l', str(binary))
    platforms = re.findall(r'cmd LC_BUILD_VERSION\s+cmdsize \d+\s+platform (\S+)', commands)
    require(all(platform in ('1', 'MACOS') for platform in platforms),
            'Unexpected Mach-O platform: ' + binary.name)
    targets = re.findall(r'\bminos\s+([\d.]+)', commands)
    targets += re.findall(r'cmd LC_VERSION_MIN_MACOSX\s+cmdsize \d+\s+version ([\d.]+)', commands)
    require(bool(targets), 'Missing deployment target: ' + binary.name)
    minimum = max(version(target) for target in targets)
    require(minimum <= version(ceiling),
            'Runtime requires macOS newer than ' + ceiling + ': ' + binary.name)
    return minimum

def audit(bundle, unsigned=False):
    bundle = bundle.resolve()
    contents = bundle / 'Contents'
    info = plistlib.loads((contents / 'Info.plist').read_bytes())
    require(info.get('CFBundleName') == 'LetsAssist' and info.get('CFBundleDisplayName') == 'LetsAssist',
            'Application name must be LetsAssist')
    require(info.get('CFBundleSupportedPlatforms') == ['MacOSX'],
            'Bundle must explicitly declare MacOSX to avoid iOS classification')
    require(version(info['LSMinimumSystemVersion']) == version('13.0'),
            'Info.plist must declare macOS 13.0')
    require(info.get('CFBundleAllowMixedLocalizations') is True,
            'System framework localization must follow the peer language')
    executable = contents / 'MacOS' / info['CFBundleExecutable']
    libraries = sorted((contents / 'Frameworks').glob('*.dylib'))
    expected = {
        'libletsassist_user_vault.dylib',
        'libletsassist_video.dylib',
    }
    names = {p.name for p in libraries}
    require(expected <= names, 'Missing dynamically loaded runtime library')
    for name in names - expected:
        require(re.fullmatch(r'lib(?:avcodec|avutil|swscale)\.\d+\.dylib', name),
                'Unexpected runtime: ' + name)
    require({'libavcodec.63.dylib', 'libavutil.61.dylib', 'libswscale.10.dylib'} <= names,
            'FFmpeg 9 runtime library majors do not match the compiled bridge')
    for stem in ('avcodec', 'avutil', 'swscale'):
        require(sum(n.startswith('lib' + stem + '.') for n in names) == 1,
                'Missing or stale FFmpeg runtime: ' + stem)
    allowed = {executable, contents / 'Info.plist', *libraries}
    for name in ('Tailcat.txt', 'Tailscale.txt'):
        notice = contents / 'Resources/Licenses' / name
        require(notice.is_file(), 'Missing Tailcat dependency notice: ' + name)
        allowed.add(notice)
    require(info.get('CFBundleIconFile') == 'LetsAssist.icns', 'Application icon not declared')
    icon = contents / 'Resources/LetsAssist.icns'
    reference = Path(__file__).resolve().parent.parent / 'assets/app-icon/LetsAssist.icns'
    require(icon.is_file() and icon.read_bytes() == reference.read_bytes(),
            'Application icon missing or differs from the approved resource')
    allowed.add(icon)
    package_info = contents / 'PkgInfo'
    if package_info.exists():
        require(package_info.read_bytes() in (b'APPL????', b'APPL????\n'),
                'Invalid application package metadata')
        allowed.add(package_info)
    for path in bundle.rglob('*'):
        require(not path.is_symlink(), 'Unexpected bundle symlink: ' + str(path))
        if not path.is_file():
            continue
        relative = path.relative_to(contents)
        require(path in allowed or relative.parts[0] == '_CodeSignature',
                'Unexpected bundle payload (sources, logs and credentials must stay outside): ' + str(relative))
    minimum = (0, 0, 0)
    for binary in [executable, *libraries]:
        minimum = max(minimum, check_deployment(binary))
        for line in output('otool', '-L', str(binary)).splitlines():
            if not line.startswith(('\t', ' ')):
                continue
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
        if binary.name == 'libletsassist_video.dylib':
            decoder_exports = {'_la_mac_video_' + name for name in ('open', 'send', 'receive', 'error', 'close')}
            for arch in output('lipo', '-archs', str(binary)).split():
                symbols = set(output('nm', '-arch', arch, '-gUj', str(binary)).splitlines())
                require(decoder_exports <= symbols, 'Missing FFmpeg decoder exports for ' + arch)
    require(version(info['LSMinimumSystemVersion']) >= minimum,
            'Info.plist claims an OS older than the native runtimes support')
    require(info.get('NSHighResolutionCapable') is True, 'Retina support missing')
    if not unsigned:
        output('codesign', '--verify', '--deep', '--strict', str(bundle))
    print('PASS target CPU, macOS 13.0 deployment ceiling, runtime closure, payload allowlist, no test exports and Retina')
    print('PASS application icon resource and Info.plist declaration')
    if not unsigned:
        print('PASS strict signature')
    print('Version: ' + info['CFBundleShortVersionString'])
    print('Bundle identity: ' + info['CFBundleIdentifier'])
    print('Declared minimum macOS: ' + info['LSMinimumSystemVersion'])
    print('Runtime libraries: ' + str(len(libraries)))

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('bundle', type=Path)
    parser.add_argument('--unsigned', action='store_true',
                        help='Validate a development bundle before signing; final bundles still require strict signature verification')
    args = parser.parse_args()
    audit(args.bundle, args.unsigned)
