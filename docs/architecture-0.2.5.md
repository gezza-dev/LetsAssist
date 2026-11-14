# LetsAssist 0.2.5 architecture

## Scope

Version `0.2.5` adds a local H.264 encoding prototype. The wire protocol and ALPN remain `0.2.1`.
There are no video messages, no video QUIC stream, and no receiver renderer, so no capture or encoded
video leaves the computer.

## Platform-neutral video boundary

`src/video` defines `IVideoEncoder`, `IEncodedVideoPacketSink`, H.264 configuration and packet records,
and `TVideoEncodingPipeline`. The pipeline adapts the capture worker's `ICaptureFrameSink` to an encoder
without importing Windows or transport units. Buffers are borrowed only during synchronous callbacks;
producers clear temporary encoded data after delivery.

The capture worker now recognizes the optional `ICaptureFrameSinkLifecycle`. It invokes startup and
shutdown callbacks on its own thread. The video pipeline uses shutdown to drain and reset its encoder,
so Media Foundation startup, transform use, drain, COM release, and shutdown occur on the same owner
thread.

## Windows Media Foundation implementation

The isolated Windows layer contains:

- `MediaFoundationMinimal.pas`, declaring only the COM interfaces, records, constants, GUIDs, and
  functions used by this prototype;
- `WindowsMediaFoundationH264Encoder.pas`, activating the Windows software H.264 MFT;
- a BGRA32-to-NV12 converter using BT.601 limited-range coefficients;
- timestamped input samples, bounded output buffers, key-frame metadata, and deterministic drain.

Output is frame-aligned Annex B H.264. Tests confirm that the stream contains sequence and picture
parameter sets (SPS/PPS) and at least one key frame. The current encoder does not persist packets.

## Verification

An independent C oracle compiles against the installed Windows SDK and freezes the three MFT record
sizes plus the COM slots used for media types, samples, input, output, and messages. Pascal tests then:

- activate the system H.264 encoder and verify its one-input/one-output topology;
- encode twelve 320x240 synthetic frames and validate non-empty H.264 output, key-frame metadata,
  SPS/PPS, and end-of-stream drain;
- run synthetic capture, the platform-neutral pipeline, and Media Foundation together on a dedicated
  worker, then verify same-thread drain/reset.

## Current limitations and next gate

- the application GUI still exposes only the local capture metrics probe;
- the encoder uses CPU BGRA-to-NV12 conversion and the software H.264 MFT;
- there is no scaling, rate control adaptation, monitor selection, cursor channel, or hardware MFT;
- there is no video message framing, QUIC stream, loss/backpressure policy, decoder, or renderer.

The next autonomous increment is application-level video framing independent of MsQuic, followed by a
separate QUIC video stream that can start only after authenticated local consent. A two-peer manual
test becomes necessary only after the receiver can decode and display that stream.
