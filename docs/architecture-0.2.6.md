# LetsAssist 0.2.6 architecture

## Scope

Version `0.2.6` adds transport-independent framing for encoded video. The control wire protocol and
ALPN remain `0.2.1`; the new framing is not registered as a control message and is not sent on the
existing MsQuic stream.

## Video wire format version 1

Every message starts with a fixed 32-byte network-byte-order header:

| Offset | Size | Field |
|---:|---:|---|
| 0 | 4 | magic `LAV1` |
| 4 | 1 | video wire version (`1`) |
| 5 | 1 | configuration, frame, or end-of-stream type |
| 6 | 1 | codec (`H.264`) |
| 7 | 1 | flags (bit 0 is key frame) |
| 8 | 8 | monotonic sequence |
| 16 | 8 | timestamp in milliseconds |
| 24 | 4 | duration in milliseconds |
| 28 | 4 | payload length |

The configuration payload is 20 bytes: width, height, frame-rate numerator, frame-rate denominator,
and target bitrate. A frame payload is one frame-aligned Annex B H.264 access unit. End of stream has
no payload. The per-message payload limit is 8 MiB.

## Ownership and parsing

`TVideoPacketFramer` maps the encoder boundary to `IVideoWireSink`, emits configuration first, and
assigns sequences. `TVideoStreamParser` accepts arbitrary byte fragments, retains incomplete data,
extracts coalesced messages, rejects unknown flags/types/codecs and oversized payloads, and clears
consumed storage. `TVideoStreamStateValidator` enforces sequence zero, exactly one configuration before
frames, and a terminal end-of-stream message.

All interfaces remain under `src/video`; they depend on neither MsQuic nor Windows. Temporary framed
buffers are zeroed after the synchronous sink returns.

## Verification and next increment

Tests include a frozen byte vector, byte-at-a-time fragmentation, multiple coalesced messages,
configuration round-trip, key-frame metadata, invalid magic, frame-before-configuration rejection,
and monotonic sequence validation. A local end-to-end test runs synthetic capture, Media Foundation
H.264, framing, parsing, and validation, producing six wire frames without network I/O.

The next increment can bind `IVideoWireSink` to a dedicated reliable QUIC stream with bounded pending
bytes. Stream creation must remain disabled until the authenticated receiver has granted local
consent. Decoder and rendering are still required before a manual two-peer video test.
