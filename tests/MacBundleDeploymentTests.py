#!/usr/bin/env python3
"""Exercise the deployment guard using real Mach-O binaries, without running them."""
import os
from pathlib import Path
import plistlib
import runpy
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
policy = runpy.run_path(str(root / 'scripts/audit-macos-bundle.py'))


def rejected(call, reason):
    try:
        call()
    except SystemExit as error:
        assert reason in str(error), str(error)
    else:
        raise AssertionError('Expected rejection: ' + reason)


with tempfile.TemporaryDirectory(prefix='LetsAssist-deployment-') as temporary:
    folder = Path(temporary)
    source = folder / 'probe.c'
    source.write_text('int main(void) { return 0; }\n')
    for target in ('26.0', '27.0'):
        binary = folder / ('arm64-' + target)
        subprocess.run(['clang', '-target', 'arm64-apple-macos' + target,
                        str(source), '-o', str(binary)], check=True)
        if target == '26.0':
            assert policy['check_deployment'](binary) == (26, 0, 0)
        else:
            rejected(lambda: policy['check_deployment'](binary), 'newer than 26.0')
    objects = []
    for arch in ('arm64', 'x86_64'):
        binary = folder / (arch + '.o')
        subprocess.run(['clang', '-target', arch + '-apple-macos26.0',
                        '-c', str(source), '-o', str(binary)], check=True)
        objects.append(binary)
    rejected(lambda: policy['check_deployment'](objects[1]), 'Unexpected architecture')
    universal = folder / 'universal.o'
    subprocess.run(['lipo', '-create', *map(str, objects), '-output', str(universal)], check=True)
    rejected(lambda: policy['check_deployment'](universal), 'Unexpected architecture')
    bundle = folder / 'MetadataProbe.app'
    (bundle / 'Contents').mkdir(parents=True)
    for target in ('25.0', '27.0'):
        (bundle / 'Contents/Info.plist').write_bytes(plistlib.dumps({'LSMinimumSystemVersion': target}))
        rejected(lambda: policy['audit'](bundle, unsigned=True), 'must declare macOS 26.0')
    environment = dict(os.environ, MACOSX_DEPLOYMENT_TARGET='27.0')
    actual = subprocess.check_output(['bash', '-c',
        'source "$1"; printf "%s" "$MACOSX_DEPLOYMENT_TARGET"', 'deployment-test',
        str(root / 'scripts/macos-build-environment.sh')], env=environment, text=True)
    assert actual == '26.0', actual

print('PASS: ARM64/macOS 26 accepted; macOS 27, Intel, Universal and incorrect bundle minimum rejected; newer ambient target overridden')
