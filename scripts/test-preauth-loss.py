"""Loopback-only QUIC silent loss before password entry; no OS network changes.

Pass MsQuicSessionIntegrationTests, its MsQuic library and a disposable PEM
certificate (with .key companion). Neither installation secrets nor real
peers are used. The relay passes 8 seconds of healthy password wait, then
silently drops both directions; both endpoints must leave the connection.
"""
import argparse
from pathlib import Path
import select
import socket
import subprocess
import tempfile
import time


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("executable", type=Path)
    parser.add_argument("library", type=Path)
    parser.add_argument("certificate", type=Path)
    args = parser.parse_args()
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as reservation:
        reservation.bind(("127.0.0.1", 0))
        server = reservation.getsockname()
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as relay, tempfile.TemporaryFile() as log:
        relay.bind(("127.0.0.1", 0))
        relay.setblocking(False)
        import os
        env = os.environ.copy()
        env["LETSASSIST_TEST_PROXY_PORT"] = str(relay.getsockname()[1])
        process = subprocess.Popen([str(args.executable.resolve()), str(args.library.resolve()),
            str(args.certificate.resolve()), str(server[1]), "127.0.0.1", "--expect-preauth-loss"],
            env=env, stdout=log, stderr=subprocess.STDOUT)
        client = None
        blackhole = False
        forwarded = dropped = 0
        deadline = time.monotonic() + 65
        try:
            while process.poll() is None:
                if time.monotonic() > deadline:
                    raise TimeoutError("Pre-authentication loss fixture exceeded 65 seconds")
                log.seek(0)
                if b"PREAUTH_BLACKHOLE" in log.read():
                    blackhole = True
                ready, _, _ = select.select([relay], [], [], 0.01)
                if not ready:
                    continue
                data, source = relay.recvfrom(65535)
                if source == server:
                    destination = client
                elif client is None or source == client:
                    client = source
                    destination = server
                else:
                    continue
                if blackhole:
                    dropped += 1
                elif destination is not None:
                    relay.sendto(data, destination)
                    forwarded += 1
        finally:
            if process.poll() is None:
                process.kill()
            code = process.wait()
        log.seek(0)
        output = log.read().decode("utf-8", errors="replace")
        print(output)
        print(f"Loopback relay: forwarded={forwarded}; silently dropped={dropped}; exit={code}")
        if code or not blackhole or not dropped or "both peers Idle" not in output:
            raise SystemExit(code or 1)


if __name__ == "__main__":
    main()
