# LetsAssist 0.2.10 architecture

## Scope

Version `0.2.10` adds the thread handoff and Lazarus rendering foundation for decoded remote frames.
The control protocol, ALPN, and `LAV1` video wire format are unchanged. The preview is present in the
GUI but the production session lifecycle does not feed it yet.

## Latest-frame handoff

`TLatestDecodedVideoFrame` implements `IDecodedVideoFrameSink` without depending on Lazarus, Windows,
or Media Foundation. Decoder callbacks copy one validated BGRA32 frame into a critical-section-protected
slot. A newer frame replaces and explicitly clears an unconsumed older frame instead of building an
unbounded display queue. The UI atomically takes ownership of the latest frame and clears it after use.

Statistics expose received, replaced, and generation counts without retaining pixel history. This
policy intentionally favors current screen state and bounded memory over displaying every decoded
frame when the UI is slower than the decoder.

## Lazarus renderer

The main form now includes a proportional remote-screen preview. Its 100 ms UI timer consumes only the
latest frame and creates a `TBitmap` through `TLazIntfImage` using an explicit top-to-bottom BGRA32 raw
image description. No LCL object is accessed from a decoder or MsQuic callback thread, and the render
path does not use a Windows-only scan-line API.

Automated tests cover replacement, generation, one-time ownership transfer, and empty-slot behavior.
The Lazarus application builds without renderer portability warnings and passes startup/clean-shutdown.
The Windows UI automation helper could not target the Lazarus window in this environment, so visual
layout inspection remains part of the later peer test.

## Next increment

The next increment must coordinate video-receiver readiness over the control protocol, then connect
the existing capture worker, adaptive encoder configuration, framing, QUIC stream, decoder, latest-frame
slot, and renderer. That completed lifecycle will require a manual two-peer screen-video test.
