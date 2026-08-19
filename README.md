# LetsAssist

LetsAssist is a modular remote-assistance project written primarily in Object Pascal with Lazarus and
Free Pascal.

The current private `0.2` development baseline is intentionally limited to Windows x64 and direct LAN
communication. The same `LetsAssist.exe` can listen for or initiate a connection. It uses MsQuic with
Schannel, a pinned peer-certificate fingerprint, and the transport-independent LetsAssist application
protocol. A temporary 80-bit support code authenticates the peers with OPAQUE before the session
becomes ready.

Implemented protocol messages:

- `HELLO`
- `PROTOCOL_VERSION`
- `PING`
- `PONG`
- `DISCONNECT`
- `AUTH_NONCE`
- `OPAQUE_CREDENTIAL_REQUEST`
- `OPAQUE_CREDENTIAL_RESPONSE`
- `OPAQUE_CREDENTIAL_FINALIZATION`
- `AUTHENTICATION_SUCCESS`

Not implemented in `0.2`: screen capture, audio, remote input, clipboard, file transfer, unattended
access, NetBird, Tailscale, Cloudflare rendezvous, relay, or public releases.

See [build and test instructions](docs/build-and-test.md), the
[0.2 architecture](docs/architecture-0.2.md), the
[0.2 wire protocol](docs/protocol-0.2.md), and the
[OPAQUE security notes](docs/security-opaque-prototype.md).

No final project license has been selected yet. The repository must remain private until at least
version `1.0` unless the project owner decides otherwise.
