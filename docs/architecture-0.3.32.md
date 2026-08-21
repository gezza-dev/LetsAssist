# LetsAssist 0.3.32 architecture

Version `0.3.32` retains selectable video profiles from
[0.3.31](architecture-0.3.31.md) and completes the initial performance measurement set with process
CPU and memory telemetry on both peers during video sessions.

The common metrics unit accepts monotonic snapshots and calculates CPU utilization normalized across
the machine's logical processors. It has no Windows, GUI, codec, or transport dependency. The isolated
Windows provider reads cumulative kernel/user process time, working-set bytes, and private bytes from
documented operating-system APIs. Both deterministic calculation tests and a live Windows capture test
cover the boundary.

Every existing five-second video telemetry interval now adds one content-free line containing CPU,
working set, and private memory. The values are local diagnostics only: they are neither transmitted to
the peer nor persisted outside the existing visible log. No pixel, input, clipboard, credential, peer
identity, or address is included.

This increment adds no application-protocol message or video payload field.
