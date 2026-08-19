# LetsAssist 0.2.8 architecture

## Scope

Version `0.2.8` connects video wire framing to the consent-gated stream and introduces the decoder
boundary and receiver pipeline. The control protocol and ALPN remain `0.2.1`, and video wire format
remains `LAV1` version 1. The production GUI still does not start capture or video transmission.

## Sender and receiver adapters

`TSessionVideoWireSink` adapts `IVideoWireSink` to the session controller, so every framed send still
passes through the ready-state and receiver-role checks introduced in `0.2.7`. The sender composes the
existing encoder, packet framer, and this adapter without adding MsQuic dependencies to capture,
encoding, or framing units.

`TSessionVideoReceivePipeline` implements the video transport observer. It incrementally parses QUIC
fragments, validates message sequence and stream state, configures `IVideoDecoder`, maps frame metadata
and payload to `TEncodedVideoPacket`, drains on end of stream, and rejects a transport FIN before the
wire end-of-stream message. Parser or decoder exceptions are captured as pipeline failure state and
never escape through the MsQuic callback thread. Access to completion and failure state is synchronized.

`LetsAssistVideoDecoderIntf` defines a platform-neutral H.264 decoder boundary and a decoded BGRA32
frame contract. Decoded frames must have non-zero dimensions, a sufficient stride, and an exact byte
count. Pixel-buffer clearing is explicit. There is no Windows or Media Foundation dependency in this
interface.

## Verification and next increment

Unit tests feed a valid stream one byte at a time and cover malformed input and premature transport
closure. The real MsQuic loopback test sends a valid configuration, a 256 KiB key frame, and end of
stream through the production adapters. It verifies byte-for-byte payload and metadata delivery,
decoder configure/drain calls, transport FIN, pending-byte drain, and subsequent control PING/PONG.

The next increment is an isolated Windows Media Foundation H.264 decoder that outputs BGRA32 through
this boundary. A renderer and production lifecycle wiring remain required before a manual peer test.
