# LetsAssist 0.3.112 architecture

Version `0.3.112` fixes the failed first connection, puts the build number
where it can be read, and closes the last route by which a fatal fault leaves
no trace.

## The failed first connection

The assisted peer's log named the fault exactly:

    HELLO: PC-GEEKOM
    PROTOCOL_VERSION: 0.3.109
    SESSION_CAPABILITIES: 0x0000000000000000 (none)

and no `AUTH_NONCE` at all. An assistant always has at least clipboard and
remote-input-send, so `(none)` cannot come from `DetermineLocalCapabilities`.
Both values had been wiped after they were prepared.

`Connect` built the local nonce and capability set, then asked the transport
to connect. The transport was already listening - since 0.3.107 the
application listens from launch - so connecting first stops the listener, and
the transport reports that stop as an idle state. `TransportStateChanged`
answers an idle state by calling `ResetAuthentication`, which clears the local
nonce and sets the capabilities to zero. That is right when a session ends and
wrong when the idle belongs to a listener the operator has just abandoned in
order to connect.

The assistant then announced no capabilities and sent an empty nonce, so no
codec could be agreed and negotiation could not finish. Whether the reset
landed before or after `Connect` finished depended on which thread ran first,
which is why the first attempt failed and the second succeeded.

The nonce and the capability set are now built in `StartNegotiation`,
immediately before they are sent. Nothing can arrive in between. `Listen` and
`Connect` no longer prepare them, so there is one place they come from.

`SessionTests` reproduces the sequence the transport logged - connect, idle,
connecting, connected - and requires the negotiation to complete. Reverting
the fix fails it with `Invalid AUTH_NONCE payload`, which is the empty nonce
arriving at the peer.

## One version number

The build number was written out by hand in four places and had already
drifted: 0.3.111 announced itself on the wire as `0.3.109`. Worse, the title
bar carried no version at all, so a peer could not be identified from a
screenshot or by the person running it.

`LetsAssistVersion` now holds it once. The window title, the protocol version,
the ALPN and the startup log line all read it from there.

## Faults that left no trace

`Application.OnException` covers the main thread's message loop. 0.3.111 added
a boundary to the four MsQuic callbacks. Neither covers a capture, encoder or
presenter thread that raises, and neither sees a runtime error - a stack
overflow or an invalid pointer operation is not an exception, and a GUI
application has no console for the runtime's own message, so the process
simply vanishes.

`InstallLastResortLogging` chains `ExceptProc` and `ErrorProc`, whose
signatures were read from the FPC 3.2.2 RTL sources rather than recalled,
writes the fault to the log file, and then lets the runtime end the process
exactly as it would have.

`LastResortLogTests` checks this end to end: the handler only runs while a
process is dying, so the test re-runs itself in a child that is meant to die
and reads what the child left behind.

## Still open

The assisted peer disappeared after the failed first attempt, at the point
where it had recorded the incomplete authentication and was about to go back
to listening. Nothing was logged, and 0.3.111's callback boundary did not
report it, so it was not raised inside an MsQuic handler. It is not explained
here. What has changed is that the same disappearance would now name itself.

The assistant's side of that run would confirm the rest: with an empty nonce
the encoder raises inside the connection callback, and 0.3.111's boundary
should have logged it and refused the event, which is what the assisted peer
saw as a peer-initiated shutdown.
