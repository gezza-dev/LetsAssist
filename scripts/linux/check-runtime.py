#!/usr/bin/env python3
"""Read-only preflight for the Linux runtime (Wayland and X11); no portal request."""
import ctypes
import os
from pathlib import Path
import subprocess
import sys

def main():
    binary = Path(sys.argv[1]).resolve()
    for name in ('LetsAssist', 'libletsassist_video.so', 'libletsassist_capture.so',
                 'libavcodec.so.63', 'libavutil.so.61', 'libswscale.so.10'):
        target = binary / name
        if not target.is_file():
            raise RuntimeError(f'Missing package file: {name}')
        result = subprocess.run(['ldd', str(target)], capture_output=True, text=True, timeout=10)
        if result.returncode or 'not found' in result.stdout:
            raise RuntimeError(f'Unresolved runtime dependencies for {name}; see README-LINUX.txt')
    if not (binary / 'LetsAssist.ico').is_file():
        raise RuntimeError('Missing application icon: LetsAssist.ico')
    for leaf in ('letsassist-pac.py', 'pacutils.js', 'letsassist-gnome.py'):
        if not (binary / leaf).is_file():
            raise RuntimeError('Missing desktop helper: ' + leaf)
    ctypes.CDLL('libduktape.so.207')
    ctypes.CDLL('libXcursor.so.1')
    session_type = os.environ.get('XDG_SESSION_TYPE', '').lower()
    if session_type == 'wayland' and not os.environ.get('DBUS_SESSION_BUS_ADDRESS'):
        raise RuntimeError('The desktop D-Bus session is unavailable for Wayland')
    print(f'LetsAssist Linux runtime: ELF dependencies verified (session={session_type or "x11/headless"})')

if __name__ == '__main__':
    try:
        main()
    except (RuntimeError, OSError, subprocess.SubprocessError) as error:
        print(f'LetsAssist: {error}', file=sys.stderr)
        raise SystemExit(1)
