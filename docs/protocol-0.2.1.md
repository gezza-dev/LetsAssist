# LetsAssist application protocol 0.2.1

## Transport independence

The application protocol is an ordered byte stream independent of MsQuic, UDP addresses, VPNs,
rendezvous, and relay services. Version `0.2.1` uses one reliable bidirectional QUIC stream with ALPN
`letsassist-0.2.1`.

## Frame header

All multi-byte integers use network byte order.

| Offset | Size | Field |
|---:|---:|---|
| 0 | 4 | Magic bytes `LAS1` |
| 4 | 1 | Protocol major version (`0`) |
| 5 | 1 | Protocol minor version (`2`) |
| 6 | 2 | Message type |
| 8 | 4 | Payload length |
| 12 | N | Payload |

The patch version is negotiated in `PROTOCOL_VERSION`; it is not duplicated in the fixed frame header.
The general payload limit is 65,536 bytes. OPAQUE messages are additionally limited to 4,096 bytes.
Unknown types, invalid framing, duplicate identity fields, or messages invalid for the current
role/state terminate the session.

## Message types

| Value | Name | Payload |
|---:|---|---|
| 1 | `HELLO` | UTF-8 peer name, 1 to 255 bytes |
| 2 | `PROTOCOL_VERSION` | Major, minor, and patch byte (`0`, `2`, `1`) |
| 3 | `PING` | Unsigned 64-bit nonce |
| 4 | `PONG` | Nonce copied from `PING` |
| 5 | `DISCONNECT` | UTF-8 diagnostic reason |
| 6 | `AUTH_NONCE` | 32 random bytes |
| 7 | `OPAQUE_CREDENTIAL_REQUEST` | Serialized OPAQUE request |
| 8 | `OPAQUE_CREDENTIAL_RESPONSE` | Serialized OPAQUE response |
| 9 | `OPAQUE_CREDENTIAL_FINALIZATION` | Serialized OPAQUE finalization |
| 10 | `AUTHENTICATION_SUCCESS` | Empty |
| 11 | `CONSENT_REQUEST` | Empty |
| 12 | `CONSENT_GRANTED` | Empty |
| 13 | `CONSENT_DENIED` | Optional UTF-8 diagnostic reason, at most 256 bytes |

## Authentication and consent flow

The receiver generates a 16-character base-32 support code (80 random bits), formatted in four
groups. The user communicates it out of band. The code is never placed in a protocol frame or log.

1. Both peers send `HELLO`, `PROTOCOL_VERSION`, and a fresh `AUTH_NONCE` after QUIC/TLS connects.
2. Both construct the same canonical authentication context.
3. The assistant sends `OPAQUE_CREDENTIAL_REQUEST`.
4. The receiver sends `OPAQUE_CREDENTIAL_RESPONSE`.
5. The assistant validates the response, derives a 64-byte session key, and sends
   `OPAQUE_CREDENTIAL_FINALIZATION`.
6. The receiver validates the finalization, derives the same key, enters `Awaiting consent`, and sends
   `AUTHENTICATION_SUCCESS`.
7. The assistant enters `Awaiting consent` and sends `CONSENT_REQUEST`.
8. Only the receiving user can choose `CONSENT_GRANTED` or `CONSENT_DENIED`. Both peers enter `Ready`
   only after `CONSENT_GRANTED`. Denial closes the connection without entering `Ready`.

The Windows GUI rejects an unanswered request after 60 seconds. That timeout is a local policy, not a
wire-protocol timer. `PING`, `PONG`, and future assistance messages are rejected before `Ready`.

## Canonical authentication context

```text
UTF-8 "LetsAssist OPAQUE transcript v1"
00
protocol major
protocol minor
protocol patch
receiver role byte (0)
receiver name length (1 byte)
receiver UTF-8 name
receiver 32-byte nonce
assistant role byte (1)
assistant name length (1 byte)
assistant UTF-8 name
assistant 32-byte nonce
```

Role ordering is fixed, so both peers calculate identical bytes. A nonce, peer name, role, or protocol
version mismatch causes OPAQUE authentication to fail.

Diagnostic reasons must never contain support codes, session keys, tokens, certificate private keys,
screen contents, or file contents.
