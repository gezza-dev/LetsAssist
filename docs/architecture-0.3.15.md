# LetsAssist 0.3.15 architecture

Version `0.3.15` retains the authenticated collaboration path from
[0.3.14](architecture-0.3.14.md) and adds a receiver-side authentication retry throttle. The throttle
is implemented in a transport-independent security unit and uses monotonic milliseconds supplied by
the session layer.

An authentication attempt is incomplete when a receiver connection closes before OPAQUE verifies the
assistant. The receiver does not try to infer whether the cause was a wrong password, a deliberate
abort, or a transport interruption: OPAQUE intentionally does not disclose the assistant's local
verification result. Each incomplete attempt delays listener restart by 2, 5, 15, 30, and then at
most 60 seconds. The counter saturates at five and a completed OPAQUE authentication resets it.

The throttle is process-local and thread-safe. It never sleeps or blocks a QUIC callback. The Lazarus
timer reads the remaining delay, disables **Start listening**, and displays a seconds countdown in the
button caption. Passwords, peer addresses, and session content are excluded from throttle diagnostics.

This is a bounded protection for the supervised LAN prototype. Future Internet rendezvous still needs
durable per-ID and per-source limits plus abuse monitoring; this local mechanism does not replace them.
