# Reconnect after diagnostic shutdown — 0.3.213

The first LAN session in the 0.3.212 physical test completed video and diagnostic
transfer. On the assisted machine, `Idle: Connection closed` was followed by
`Disconnecting: Local disconnect requested`. Final session cleanup did not run.
The next connection attempt ended the assisted process with Windows assertion
status `0xC0000420` inside MsQuic.

Two defects were found:

* The diagnostic timer can enter while Ready and request disconnection after a
  worker has already completed shutdown. An unconditional state notification
  could overwrite Idle, preventing the main form's final cleanup condition.
* The listener's busy path returned success for a new connection without a
  callback or a closed handle. MsQuic 2.5.8 explicitly asserts this contract in
  `src/core/listener.c`. The observed crash is consistent with this defect;
  the physical log does not contain a stack proving the exact assertion site.

The transport now serializes state transitions and observer notifications with
a separate critical section. Repeated Disconnecting and transitions to
Disconnecting from Idle/Listening are ignored. Late Disconnect and SendFinal
therefore cannot resurrect a closed session. SessionController delegates the
final-send state transition to the transport, and the diagnostic timer checks
Ready again before requesting shutdown. Existing final cleanup remains gated
against stale Idle events from a previous connection.

A busy listener returns a failure status, leaving the new handle owned by
MsQuic. It neither shuts down nor accepts an unconfigured handle. The active
session remains unaffected.

Existing Pascal exception guards at the four C callback boundaries remain in
place. Callback failures now include the exception address and module-relative
offset. Fatal Windows reports name assertion failure and include thread ID,
flags, module offset and bounded raw exception arguments. These reports are
best effort; they do not attempt to resume a process after a native assertion
or memory corruption, and do not replace a crash dump or stack trace.

Regression coverage uses real MsQuic connections: reject an additional client
while a session is active and while its completed handle awaits cleanup;
issue session/transport/final-send disconnect requests after Idle; then perform
three authenticated reconnects using the same controllers and transports.
The network harness exercises both TLS backends and address-family combinations.
Fault-report tests check module-relative offsets and assertion status naming.

Physical acceptance: install 0.3.213 on both peers. Connect, disconnect and
reconnect at least five times without restarting either app, including immediate
reconnect and reconnect after roughly one minute. Check that the assisted app
remains listening and each session gets its own log. Repeat on mobile after LAN
passes. The viewer/log-window changes and diagnostic transfer window from
0.3.212 remain included.

Rollback: tag `codex/pre-reconnect-fix-0.3.212-20260908` and runtime checkpoint
`artifacts/checkpoints/before-reconnect-fix-0.3.212`.

Validation: the full fresh `scripts/test.ps1` run passed, including core,
application/layout, both MsQuic backends, capture, video, input and crypto.
The real network runs completed 15 authenticated reconnects and 20 safe
additional-connection rejections across five configurations. Evidence:
`artifacts/reconnect-0.3.212/acceptance-0.3.213.log`.
