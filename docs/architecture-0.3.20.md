# LetsAssist 0.3.20 architecture

Version `0.3.20` retains the native guarded clipboard handling from
[0.3.19](architecture-0.3.19.md) and completes the missing ready-session heartbeat timeout.

`LetsAssistHeartbeat` is a transport- and platform-independent monotonic tracker. It permits one
outstanding `PING`, retains its nonce, accepts only the matching `PONG`, and expires it after 15
seconds. Additional scheduled heartbeats cannot replace the pending nonce or extend its deadline.

The session controller owns the tracker. A timeout transitions the session to `Disconnecting`, which
immediately revokes remote-input permission through the existing state boundary, and closes the
transport without attempting to send a final message to an unresponsive peer. Normal transport
shutdown then returns the GUI to `Idle`; video and pending session state are released by the existing
lifecycle. The GUI timer supplies monotonic time but contains no heartbeat correlation policy.

This increment deliberately does not add automatic reconnection. Reconnection and physical-path
migration require a separate session-resumption design before Internet or VPN transports are added.
