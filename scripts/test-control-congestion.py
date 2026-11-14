"""Local-only QUIC integration through a bounded delayed/rate-limited UDP path.

Run after build-network.ps1, passing a test certificate thumbprint (not a key).
No OS network settings, external peers, or privileges are used. Synthetic
latency/rate are not a reproduction of radio loss or of the NetBird tunnel.
"""
import argparse
import heapq
import os
from pathlib import Path
import select
import socket
import subprocess
import time


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--thumbprint", required=True)
    parser.add_argument("--kbps", type=int, default=1000)
    parser.add_argument("--delay-ms", type=int, default=150)
    args = parser.parse_args()
    if args.kbps <= 0 or args.delay_ms < 0:
        parser.error("rate must be positive and delay nonnegative")
    root = Path(__file__).resolve().parent.parent
    output = root / "artifacts" / "control-protection-tests"
    output.mkdir(parents=True, exist_ok=True)
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as reservation:
        reservation.bind(("127.0.0.1", 0))
        server = reservation.getsockname()
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as proxy:
        proxy.bind(("127.0.0.1", 0))
        proxy.setblocking(False)
        env = os.environ.copy()
        env["LETSASSIST_TEST_PROXY_PORT"] = str(proxy.getsockname()[1])
        command = [str(root / "artifacts/bin/MsQuicSessionIntegrationTests.exe"),
                   str(root / "artifacts/bin/msquic.dll"), args.thumbprint,
                   str(server[1]), "127.0.0.1"]
        log = output / f"congestion-{args.kbps}kbps-{args.delay_ms}ms.log"
        with log.open("w", encoding="utf-8") as stream:
            process = subprocess.Popen(command, env=env, stdout=stream,
                                       stderr=subprocess.STDOUT,
                                       creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
            queue = []
            next_free = [0.0, 0.0]
            client = None
            sequence = 0
            forwarded = dropped = peak = 0
            deadline = time.monotonic() + 120
            try:
                while process.poll() is None:
                    now = time.monotonic()
                    if now > deadline:
                        raise TimeoutError("constrained QUIC probe exceeded 120 seconds")
                    while queue and queue[0][0] <= now:
                        _, _, destination, data = heapq.heappop(queue)
                        proxy.sendto(data, destination)
                        forwarded += 1
                    ready, _, _ = select.select([proxy], [], [], 0.001)
                    if not ready:
                        continue
                    data, source = proxy.recvfrom(65535)
                    if source == server:
                        destination, direction = client, 0
                    elif client is None or source == client:
                        client = source
                        destination, direction = server, 1
                    else:
                        continue
                    if destination is None:
                        continue
                    if len(queue) >= 4096:
                        dropped += 1
                        continue
                    # Each direction has its own serializer and propagation delay.
                    start = max(time.monotonic(), next_free[direction])
                    next_free[direction] = start + len(data) * 8 / (args.kbps * 1000)
                    due = next_free[direction] + args.delay_ms / 1000
                    heapq.heappush(queue, (due, sequence, destination, data))
                    sequence += 1
                    peak = max(peak, len(queue))
            finally:
                if process.poll() is None:
                    process.kill()
                code = process.wait()
        print(f"rate={args.kbps} kbit/s per direction; delay={args.delay_ms} ms per direction; "
              f"forwarded={forwarded}; dropped={dropped}; peak queued={peak}; exit={code}")
        print(log.read_text(encoding="utf-8", errors="replace"))
        if code or dropped:
            raise SystemExit(code or 1)


if __name__ == "__main__":
    main()
