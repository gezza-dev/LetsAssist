#!/usr/bin/env python3
"""Two real GUI processes, real QUIC/auth/video, explicit desktop portal consent.
Uses temporary app state and passwords; never prints credentials or saves pixels.
"""
import os
from pathlib import Path
import subprocess
import tempfile
import time

root = Path(__file__).resolve().parents[1]
out = root / 'artifacts/linux-x86_64'
if os.environ.get('LETSASSIST_GUI_RESOLUTION_TEST') == '1':
    # This fixture changes the physical display, so an independent production
    # session would correctly treat its transitions as an external change.
    if subprocess.run(['pgrep', '-x', 'LetsAssist'], stdout=subprocess.DEVNULL).returncode == 0:
        raise RuntimeError('Close the production app before the physical resolution regression')
with tempfile.TemporaryDirectory(prefix='gui-session-', dir=out) as directory:
    workspace = Path(directory)
    processes = []
    logs = []
    try:
        for role in ('server', 'client'):
            if role == 'client':
                deadline = time.monotonic() + 15
                while not (workspace / 'server-ready').exists():
                    if processes[0].poll() is not None or time.monotonic() > deadline:
                        raise RuntimeError('The server failed to reach listening state; see fixture log')
                    time.sleep(.05)
            environment = os.environ.copy()
            environment.update(XDG_DATA_HOME=str(workspace / role / 'data'),
                               XDG_STATE_HOME=str(workspace / role / 'state'))
            log = (out / 'logs' / ('gui-session-' + role + '.log')).open('w')
            logs.append(log)
            command = [str(out / 'bin/LinuxGuiSessionProbe'), role, str(workspace)]
            if role == 'client' and os.environ.get('LETSASSIST_GUI_PROBE_GDB') == '1':
                command = ['gdb','--batch','-ex','set print frame-arguments none',
                           '-ex','handle SIGPIPE nostop noprint pass','-ex','run',
                           '-ex','bt 20','--args'] + command
            processes.append(subprocess.Popen(command, cwd=root, env=environment,
                                             stdout=log, stderr=subprocess.STDOUT))
        print('Real GUI session started; waiting for the KDE desktop grant', flush=True)
        deadline = time.monotonic() + 610
        while any(process.poll() is None for process in processes):
            if time.monotonic() > deadline:
                raise TimeoutError('GUI session fixture deadline exceeded')
            if any(process.poll() not in (None, 0) for process in processes):
                raise RuntimeError('GUI session process failed; see fixture log')
            time.sleep(.1)
        for role, process in zip(('server', 'client'), processes):
            if process.returncode:
                raise RuntimeError(f'GUI session {role} failed ({process.returncode}); see fixture log')
        print('PASS two real GUI processes: temporary identities, password prompt, QUIC/OPAQUE, portal video and cleanup')
    finally:
        for process in processes:
            if process.poll() is None:
                process.terminate()
                try:
                    process.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()
        for log in logs:
            log.close()
        # Retain only resolution diagnostics; private fixture credentials and state are removed.
        for session_log in workspace.glob('*/data/LetsAssist/Logs/*'):
            if session_log.is_file():
                for line in session_log.read_text(errors='replace').splitlines():
                    if any(phrase in line for phrase in ('Remote screen resolution applied:', 'Screen resolution command failed:', 'Screen resolution restore failed:', 'Session error:', 'Qt monitor geometry pending:')):
                        print(line, flush=True)
