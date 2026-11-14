# LetsAssist 0.2.1 architecture

## Scope

Version `0.2.1` adds explicit, per-connection local consent to the authenticated Windows x64 LAN
prototype. It remains a networking and security foundation, not a remote-desktop implementation.

## Layers

```text
Lazarus LCL GUI
      |
Session controller: authentication and consent state machine
      |                    |
Protocol/framing       Pascal crypto facade
      |                    |
ILetsAssistTransport   versioned C ABI
      |                    |
Windows MsQuic         letsassist_crypto.dll / opaque-ke
      |
MsQuic / Schannel / UDP
```

The common protocol, security context, and session units remain free of Windows dependencies. The GUI
owns the 60-second prompt timeout. MsQuic and Schannel remain under the Windows platform layer.

## Trust and consent model

QUIC supplies TLS 1.3 encryption. The assistant pins the receiver certificate fingerprint. OPAQUE
authenticates knowledge of the temporary support code without transmitting it. After both checks pass,
the assistant sends an authenticated consent request and both peers remain outside `Ready` until the
receiving user explicitly accepts it.

The receiving user can reject immediately, disconnect, or let the prompt expire. Each outcome closes
the session without activating assistance. Consent is valid only for that connection and grants no
background or unattended access. Future screen and input capabilities will still need clearly scoped
authorization decisions before they are enabled.

The OPAQUE transcript binds protocol version `0.2.1`, receiver/assistant roles, both peer names, and two
fresh 32-byte nonces. The derived key is retained only for the active session and cleared on shutdown.
It is not yet used to encrypt media because media channels do not exist in `0.2.1`.

## Threading

MsQuic callbacks drive framing, session negotiation, authentication, and consent messages. UI changes
are queued and drained by the LCL main thread. The state transition to a pending consent request occurs
before observers are notified, preventing the UI from accepting against an incomplete callback.

## Remaining security gates

- Independent review of the OPAQUE wrapper and protocol integration.
- Capability-specific consent for future screen and input channels.
- Rate limiting beyond the current one-attempt, one-connection listening cycle.
- Signed production binaries and a production certificate/device-identity policy.
- Windows ARM64 ABI/build validation, followed by macOS and Linux backends.

Unattended access, rendezvous, relay, VPN integration, screen, audio, input, clipboard, and file
transfer remain out of scope.
