# Late heartbeat handling during shutdown — 0.3.216

In a physical 0.3.215 mobile session, a PING arrived after the local session
entered Disconnecting. The Ready-only guard incorrectly reported “PING received
before authentication” and briefly changed the closing session to Failed.
The diagnostic bundle still completed and the connection closed normally.

PING and PONG are now discarded while Disconnecting if the session retains a
full authenticated session key. This produces a debug entry without sending a
reply, changing shutdown state or restarting heartbeat timers. Ready-state
nonce validation and heartbeat handling remain unchanged. Packets received
without an authenticated session, including an unauthenticated shutdown, still
fail the protocol guard. Normal final cleanup clears the session key.

Regression tests deliver repeated late PING/PONG packets to both authenticated
roles and check the state, send count and heartbeat timeout behavior. Separate
tests reject both message types before authentication and during an
unauthenticated shutdown. A fresh build and the full scripts/test.ps1 suite
passed (exit 0), including session, GUI, network, capture, video, input and
cryptography tests.

The three physical 0.3.215 assisted exports were also compared directly with
their native files after the network share became available. All exported bytes
match exactly: 54,665 bytes for LAN and 76,626 / 52,501 bytes for mobile. The
native files additionally contain events after the declared snapshot, including
heartbeat, disconnect, network cleanup and password rotation. Bundle completion
therefore means complete through the declared snapshots, not every later line
written locally after transport shutdown.

Physical acceptance: update both peers to 0.3.216, perform a mobile session,
disconnect and reconnect several times, then repeat on LAN. Inspect shutdown
logs for the absence of spurious PING/PONG authentication failures and verify
the diagnostic manifests. Late-packet debug entries appear only when packets
actually arrive during authenticated shutdown.
