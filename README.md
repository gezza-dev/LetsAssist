# LetsAssist

LetsAssist is a modular remote-assistance project written primarily in Object Pascal with Lazarus and
Free Pascal.

The current private `0.1` development baseline is intentionally limited to Windows x64 and direct LAN
communication. The same `LetsAssist.exe` can listen for or initiate a connection. It uses MsQuic with
Schannel, a pinned peer-certificate fingerprint, and the transport-independent LetsAssist application
protocol.

Implemented protocol messages:

- `HELLO`
- `PROTOCOL_VERSION`
- `PING`
- `PONG`
- `DISCONNECT`

Not implemented in `0.1`: screen capture, audio, remote input, clipboard, file transfer, unattended
access, NetBird, Tailscale, Cloudflare rendezvous, relay, or public releases.

See [build and test instructions](docs/build-and-test.md), the
[0.1 architecture](docs/architecture-0.1.md), and the
[wire protocol](docs/protocol-0.1.md).

An isolated, post-`0.1` [OPAQUE security prototype](docs/security-opaque-prototype.md) is also present.
It is intentionally not connected to the Pascal application or the QUIC protocol yet.

No final project license has been selected yet. The repository must remain private until at least
version `1.0` unless the project owner decides otherwise.
