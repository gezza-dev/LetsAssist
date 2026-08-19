# LetsAssist application protocol 0.3.0

## Transport independence

The application protocol is an ordered byte stream independent of MsQuic, UDP addresses, VPNs,
rendezvous, and relay services. Version `0.3.0` uses a reliable bidirectional control stream and an
optional reliable unidirectional video stream in the same QUIC connection with ALPN
`letsassist-0.3.0`. The video stream carries the independent `LAV1` framing defined by the video layer.

## Frame header

All multi-byte integers use network byte order.

| Offset | Size | Field |
|---:|---:|---|
| 0 | 4 | Magic bytes `LAS1` |
| 4 | 1 | Protocol major version (`0`) |
| 5 | 1 | Protocol minor version (`3`) |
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
| 2 | `PROTOCOL_VERSION` | Major, minor, and patch byte (`0`, `3`, `0`) |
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
| 14 | `VIDEO_RECEIVE_READY` | Empty |

## Authentication, consent, and video flow

The receiver generates a 16-character base-32 support code (80 random bits), formatted in four
groups. The user communicates it out of band. The code is never placed in a protocol frame or log.

1. Both peers send `HELLO`, `PROTOCOL_VERSION`, and a fresh `AUTH_NONCE` after QUIC/TLS connects.
2. Both construct the same canonical authentication context.
3. The assistant sends `OPAQUE_CREDENTIAL_REQUEST`; the receiver replies with
   `OPAQUE_CREDENTIAL_RESPONSE`.
4. The assistant validates the response, derives a 64-byte session key, and sends
   `OPAQUE_CREDENTIAL_FINALIZATION`.
5. The receiver validates the finalization, derives the same key, and sends
   `AUTHENTICATION_SUCCESS`.
6. The assistant sends `CONSENT_REQUEST`. Only the receiving user can grant or deny it. Both peers
   enter `Ready` only after `CONSENT_GRANTED`.
7. The ready assistant installs its decoder and sends `VIDEO_RECEIVE_READY`.
8. Only after receiving that message may the ready receiver open the video stream and send `LAV1`
   configuration, frame, and end-of-stream records.

The Windows GUI rejects an unanswered consent request after 60 seconds. `PING`, `PONG`, video
readiness, and all assistance traffic are rejected before `Ready`.

## Canonical authentication context

The OPAQUE transcript is unchanged in structure from version 0.2.1 but contains protocol bytes
`0`, `3`, `0`. It binds the fixed receiver/assistant role ordering, both UTF-8 peer names, and both
32-byte nonces. Any mismatch causes authentication to fail.

Diagnostic reasons must never contain support codes, session keys, tokens, certificate private keys,
screen contents, or file contents. The control stream never carries screen pixels.
