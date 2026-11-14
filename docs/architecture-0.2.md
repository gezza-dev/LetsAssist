# LetsAssist 0.2 architecture

## Scope

Version `0.2` adds supervised, temporary-code peer authentication to the Windows x64 LAN prototype.
It remains a networking and security foundation, not a remote-desktop implementation.

## Layers

```text
Lazarus LCL GUI
      |
Session controller and OPAQUE state machine
      |                    |
Protocol/framing       Pascal crypto facade
      |                    |
ILetsAssistTransport   versioned C ABI
      |                    |
Windows MsQuic         letsassist_crypto.dll / opaque-ke
      |
MsQuic / Schannel / UDP
```

The common protocol and session remain free of Windows units. Dynamic-library loading and OPAQUE
ownership are isolated in `src/security`; the Rust implementation is isolated in `native/crypto`.
MsQuic and Schannel remain under the Windows platform layer.

## Trust and connection model

QUIC supplies TLS 1.3 encryption. The assistant still pins the receiver certificate fingerprint.
OPAQUE authenticates knowledge of the one-time support code without sending that code over the
connection. Both mechanisms must succeed before `Ready`.

The receiver creates a fresh 80-bit code whenever listening starts. It expires after ten minutes,
is discarded when a connection closes, and is not reusable for another listening cycle. The explicit
**Start listening** action plus out-of-band code sharing provides supervised participation, but is not
a general consent or authorization system.

The OPAQUE transcript binds protocol version, receiver/assistant roles, both peer names, and two fresh
32-byte nonces. The derived key is retained only for the active session and cleared on shutdown. It is
not yet used to encrypt media because media channels do not exist in `0.2`.

## Threading

MsQuic callbacks drive framing, session negotiation, and OPAQUE transitions. UI changes are queued and
drained by the LCL main thread. Password-derived work and temporary buffers remain in the isolated
crypto boundary; logs contain message names and sizes only.

## Remaining security gates

- Independent review of the LetsAssist OPAQUE wrapper and protocol integration.
- Explicit user consent for future screen/input capabilities.
- Rate limiting beyond the current one-attempt, one-connection listening cycle.
- Signed production binaries and a production certificate/device-identity policy.
- Windows ARM64 ABI/build validation, followed by macOS and Linux backends.

Unattended access, rendezvous, relay, VPN integration, screen, audio, input, clipboard, and file
transfer remain out of scope.
