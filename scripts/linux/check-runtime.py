#!/usr/bin/env python3
"""Read-only preflight for the validated Linux candidate; no portal request."""
import ctypes
import os
from pathlib import Path
import platform
import subprocess
import sys

def main():
    if platform.machine() != 'x86_64':
        raise RuntimeError('This package requires Linux x86_64')
    if os.environ.get('XDG_SESSION_TYPE') != 'wayland':
        raise RuntimeError('Start LetsAssist from a Wayland desktop session')
    if not os.environ.get('DBUS_SESSION_BUS_ADDRESS'):
        raise RuntimeError('The desktop D-Bus session is unavailable')
    binary = Path(sys.argv[1]).resolve()
    for name in ('LetsAssist','libletsassist_crypto.so','libmsquic.so',
                 'libLetsAssistNetBird.so','libletsassist_network.so',
                 'libletsassist_settings.so','libletsassist_video.so','libletsassist_capture.so'):
        target = binary / name
        if not target.is_file():
            raise RuntimeError(f'Missing package file: {name}')
        result = subprocess.run(['ldd',str(target)],capture_output=True,text=True,timeout=10)
        if result.returncode or 'not found' in result.stdout:
            raise RuntimeError(f'Unresolved runtime dependencies for {name}; see README-LINUX.txt')
    if not (binary/'LetsAssist.ico').is_file():
        raise RuntimeError('Missing application icon: LetsAssist.ico')
    for leaf in ('chevron-down-on-light.png','chevron-down-on-dark.png'):
        if not (binary/'controls'/leaf).is_file():
            raise RuntimeError('Missing control icon: '+leaf)
    for leaf in ('letsassist-pac.py','pacutils.js','letsassist-gnome.py'):
        if not (binary/leaf).is_file():
            raise RuntimeError('Missing desktop helper: '+leaf)
    ctypes.CDLL('libduktape.so.207')
    ctypes.CDLL('libQt5Pas.so.1')
    ctypes.CDLL('libXcursor.so.1')  # Loaded dynamically by the cursor-theme fallback.
    if not Path('/usr/lib/x86_64-linux-gnu/qt5/plugins/platforms/libqwayland-generic.so').exists():
        raise RuntimeError('Install the Qt5 Wayland platform plugin (qtwayland5)')
    print('LetsAssist Linux runtime: ELF dependencies and Wayland session available')
    desktop = os.environ.get('XDG_CURRENT_DESKTOP','').upper().split(':')
    if 'GNOME' in desktop:
        print('GNOME adapters are implemented; real GNOME desktop validation is pending')
    elif 'KDE' not in desktop:
        print('Receiver desktop integration requires KDE or GNOME')

if __name__ == '__main__':
    try:
        main()
    except (RuntimeError,OSError,subprocess.SubprocessError) as error:
        print(f'LetsAssist: {error}',file=sys.stderr)
        raise SystemExit(1)
