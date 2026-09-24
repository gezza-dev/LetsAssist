#!/usr/bin/env python3
"""Stage the pinned NetBird source and proxy overlay without changing Go's cache.

Portable equivalent of prepare-netbird-proxy.ps1. Refuses to overwrite an
existing staging directory or apply patches to an unexpected source revision.
"""
import json
from pathlib import Path
import shutil
import stat
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
MODULE = 'github.com/netbirdio/netbird@v0.77.1'


def main():
    destination = ROOT / 'artifacts/netbird-proxy-source'
    if destination.exists():
        raise SystemExit(f'Staging directory already exists: {destination}')
    metadata = json.loads(subprocess.check_output(
        ['go', 'mod', 'download', '-json', MODULE], text=True))
    if metadata.get('Error') or not metadata.get('Dir'):
        raise SystemExit('Cannot locate pinned NetBird source')
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='netbird-stage-', dir=destination.parent) as temporary:
        staged = Path(temporary) / 'source'
        shutil.copytree(metadata['Dir'], staged)
        staged.chmod(staged.stat().st_mode | stat.S_IWUSR)
        # Go's module cache is read-only. Only make the private staging copy writable.
        for entry in staged.rglob('*'):
            entry.chmod(entry.stat().st_mode | stat.S_IWUSR)
        def patch(relative, before, after):
            path = staged / relative
            body = path.read_text()
            if body.count(before) != 1:
                raise SystemExit(f'Pinned NetBird patch mismatch: {relative}')
            path.write_text(body.replace(before, after))
        for relative in ('client/grpc/dialer_generic.go',
                         'shared/relay/client/dialer/ws/ws.go',
                         'shared/relay/client/dialer/race_dialer.go',
                         'client/internal/peer/env.go'):
            patch(relative, 'import (', 'import (\n\t"github.com/netbirdio/netbird/util/letsassistproxy"')
        patch('client/grpc/dialer_generic.go',
              'return dialer.DialContext(ctx, "tcp", addr)',
              'return letsassistproxy.DialContext(ctx, "tcp", addr, dialer.DialContext)')
        patch('client/grpc/dialer_generic.go',
              'conn, err := nbnet.NewDialer().DialContext(ctx, "tcp", addr)',
              'conn, err := letsassistproxy.DialContext(ctx, "tcp", addr, nbnet.NewDialer().DialContext)')
        patch('shared/relay/client/dialer/ws/ws.go',
              'c, err := customDialer.DialContext(ctx, network, addr)',
              'c, err := letsassistproxy.DialContext(ctx, network, addr, customDialer.DialContext)')
        patch('shared/relay/client/dialer/race_dialer.go',
              'func (r *RaceDial) Dial(ctx context.Context) (net.Conn, error) {',
              '''func (r *RaceDial) Dial(ctx context.Context) (net.Conn, error) {
 if letsassistproxy.Configured() {
  // A forward HTTP proxy cannot carry the QUIC relay transport.
  // Never silently fall back to a direct relay connection in proxy mode.
  for _, dfn := range r.dialerFns {
   if dfn.Protocol() == "ws" {
    attemptCtx, cancel := context.WithTimeout(ctx, r.connectionTimeout)
    defer cancel()
    r.log.Info("LetsAssist proxy: dialing relay via WebSocket")
    return dfn.Dial(attemptCtx, r.serverURL, r.serverName)
   }
  }
  return nil, fmt.Errorf("LetsAssist proxy requires a WebSocket relay dialer")
 }
'''.rstrip('\n'))
        patch('client/internal/peer/env.go', 'func IsForceRelayed() bool {',
              'func IsForceRelayed() bool {\n\tif letsassistproxy.Configured() { return true }')
        overlay = staged / 'util/letsassistproxy'
        overlay.mkdir(parents=True)
        files = list((ROOT / 'native/netbird/proxy-overlay').glob('*.go'))
        if not files:
            raise SystemExit('Missing tracked proxy overlay')
        for path in files:
            shutil.copy2(path, overlay / path.name)
        staged.rename(destination)
    print(f'Prepared {MODULE} with {len(files)} proxy overlay files: {destination}')


if __name__ == '__main__':
    main()
