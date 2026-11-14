# Static desktop delivery — 0.3.185

This implements item 1 of the
[static desktop diagnostics](video-static-diagnostics-0.3.184.md): retain the
latest image across backpressure and service an explicit refresh even when
the capture backend has no new desktop image. Watchdog classification and
automatic quality refinement remain separate work.

## Behavior and ownership

The change filter owns one latest frame. CPU pixels are copied because the
capture worker erases its buffer after submission; a GPU frame keeps a
reference to the immutable snapshot already made by Desktop Duplication.
The filter does not materialize GPU pixels. This storage also serves CPU
duplicate comparison, avoiding a second retained CPU image in the filter.
New changes replace the retained image, including during sustained pressure.
Existing encoder queues keep their own independently bounded storage.

The backpressure gate optionally reports admission through
`ICaptureFrameSinkAdmission`. A rejected image remains pending in the filter.
When capture reports no new frame, `ICaptureFrameSinkMaintenance` lets the
capture thread retry pending delivery or an explicit refresh at its existing
pace. No encoder call runs on the UI thread. Idle retries carry the current
monotonic timestamp and do not count as new desktop activity for pacing.

A refresh never bypasses backpressure. Requests coalesce while blocked, and
a request arriving during submission is preserved for the following poll.
After successful admission the filter returns to silence unless a new image,
another refresh, or a configured periodic refresh requires work. Production
still disables periodic refreshes. A request before the first image waits
for capture; it does not fabricate a frame.

Admission is not acknowledgment of network delivery or decoding. Transport
and decoder recovery retain their existing responsibilities. Backpressure
drop counters count rejected submission attempts, including retries; they
are not counts of distinct images permanently lost. The change filter's
forwarded count now includes only accepted submissions.

Storage is released on graceful shutdown, abrupt worker shutdown, sink
shutdown failure, and filter destruction. Cleanup on the capture thread
precedes backend shutdown and does not encode or drain during an abrupt stop.

## Regression checks

`VideoStaticDesktopTests --delivery-only` is built and run by the regular
video acceptance scripts. The focused runner is:

```powershell
./scripts/test-video-static.ps1 -DeliveryOnly
```

It rebuilds the four existing video boundary suites and the delivery tests
in isolated directories. The delivery tests cover CPU ownership after source
erasure, replacement of 79 blocked images, refresh under sustained pressure,
empty-capture retries, no redundant encoding after completion, a refresh
arriving during submission, bounded GPU references without readback, restart,
destruction, and worker cleanup under abrupt, graceful, and failed drain.
Capture/encoder substitutes make these assertions deterministic.

Running the diagnostic executable without `--delivery-only` additionally
checks the remaining desired behaviors. Its watchdog and automatic quality
refinement assertions are still expected to fail; they are not part of this
fix's acceptance scope.

## Local validation and physical follow-up

The focused run passed 21 delivery assertions and all four baseline suites.
Evidence is retained locally under
`artifacts/video-static-diagnostics/20260905-100134/`.
The complete build and acceptance run is recorded in
`artifacts/video-static-diagnostics/acceptance-0.3.185.log`.
`scripts/test.ps1` completed successfully, including application startup,
core/network, capture, video, input and crypto checks. On this machine the
real-screen pipeline used Desktop Duplication and produced 15 H.264 wire
frames from 15 captures. The hardware adapter encode/decode check decoded
6/6 frames. These existing hardware tests complement the deterministic
delivery checks; they do not simulate congestion between physical peers.

A two-machine session is still needed to validate actual final-image fidelity,
recovery latency and bandwidth. Run 0.3.185 on both peers, briefly congest the
connection while changing a window, then leave the desktop static as the queue
drains. Verify that the final state appears without another input event, that
an explicit keyframe request works while static, and that repeated session
shutdowns release resources. Read both logs. Do not infer a Bootcamp driver fix
or general fluidity improvement from synthetic tests.

## Rollback reference

The unchanged production baseline is commit
`1c7682c8130bd67e2ef6dfdb6bfaeae4a93096b7`, tagged
`codex/pre-video-diagnostics-0.3.184-20260905-094215`. Its verified repository
bundle, runtime files, private notes and SHA-256 manifest are under
`artifacts/checkpoints/before-video-diagnostics-20260905-094215/`.
The diagnostics-only commit is `0c525df`. Use a separate checkout of the
baseline or the saved runtime to compare builds without overwriting current
work.
