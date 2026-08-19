# LetsAssist 0.1 architecture

## Scope

Version `0.1` proves that two instances of the same Windows executable can communicate directly over
an encrypted QUIC connection in a LAN. It is a networking and protocol prototype, not yet a remote
desktop application.

## Layers

```text
Lazarus LCL GUI
      |
Session controller
      |
LetsAssist protocol and framing
      |
ILetsAssistTransport abstraction
      |
Windows MsQuic adapter
      |
MsQuic 2.5.8 / Schannel / UDP
```

- `src/common`: logging contracts with no operating-system dependency.
- `src/protocol`: message types, bounded framing, encoding, and incremental decoding.
- `src/session`: session state machine and abstract transport contracts.
- `src/transport/msquic`: isolated Pascal declarations for the MsQuic API v2 ABI.
- `src/platform/windows`: Schannel certificate inspection and the Windows MsQuic adapter.
- `src/gui`: the Lazarus application and its thread-safe UI event queue.

The common, protocol, and session units do not import Windows or MsQuic units.

## Connection model

The listener and initiator use ALPN `letsassist-0.1` and one reliable bidirectional QUIC stream. The
initiator validates the SHA-256 fingerprint of the listener certificate before the session becomes
connected. Both peers then send `HELLO` and `PROTOCOL_VERSION`.

The session becomes ready only after both identity messages have been received and version `0.1` has
been accepted. A five-second GUI heartbeat sends `PING`; the peer returns `PONG` with the same nonce.

`DISCONNECT` is queued on the application stream before QUIC shutdown begins. Outstanding sends are
allowed to complete so the peer receives the reason before the transport closes.

## Threading

MsQuic invokes transport callbacks on its worker threads. Protocol and session handling occur from
those callbacks. The LCL form is never updated from an MsQuic thread: log, state, and message events are
placed in a locked queue and drained by an LCL timer on the main thread.

## Security boundary

QUIC supplies encrypted TLS 1.3 transport. The client performs explicit certificate fingerprint
pinning; the certificate must be compared out of band between the two users.

Version `0.1` does not authenticate a human user and has no password or consent workflow. It must not be
described or deployed as a production remote-assistance system. Password authentication, PAKE,
consent, rate limiting, and device identity belong to later security increments.
