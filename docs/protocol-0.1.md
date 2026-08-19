# LetsAssist application protocol 0.1

## Transport independence

The application protocol is defined as an ordered byte stream. It does not reference MsQuic handles,
UDP addresses, NetBird, Tailscale, or Cloudflare. Version `0.1` carries it on one reliable
bidirectional QUIC stream.

## Frame header

All multi-byte integers use network byte order.

| Offset | Size | Field |
|---:|---:|---|
| 0 | 4 | Magic bytes `LAS1` |
| 4 | 1 | Protocol major version (`0`) |
| 5 | 1 | Protocol minor version (`1`) |
| 6 | 2 | Message type |
| 8 | 4 | Payload length |
| 12 | N | Payload |

The maximum payload is 65,536 bytes. Unknown message types, invalid magic, oversized payloads, and
unsupported versions terminate the session.

## Message types

| Value | Name | Payload |
|---:|---|---|
| 1 | `HELLO` | UTF-8 peer name |
| 2 | `PROTOCOL_VERSION` | Two bytes: major and minor |
| 3 | `PING` | Unsigned 64-bit nonce |
| 4 | `PONG` | Unsigned 64-bit nonce copied from `PING` |
| 5 | `DISCONNECT` | UTF-8 diagnostic reason |

`HELLO` and `PROTOCOL_VERSION` are sent by both peers immediately after the QUIC application stream is
ready. A session reaches `Ready` only after receiving both messages.

The `DISCONNECT` reason is diagnostic text and must never contain passwords, tokens, certificate
private keys, screen contents, file contents, or other sensitive material.
