# LetsAssist 0.2.9 architecture

## Scope

Version `0.2.9` implements the isolated Windows H.264 decoder behind the transport-neutral boundary
introduced in `0.2.8`. The control protocol, ALPN, and `LAV1` video wire format are unchanged. The
production GUI does not yet start video or display decoded frames.

## Media Foundation decoder

`TWindowsMediaFoundationH264Decoder` activates the in-box software `CMSH264DecoderMFT`, accepts the
Annex B H.264 access units produced by the existing encoder, and requests NV12 output. It owns COM and
Media Foundation startup, transform messages, input/output samples, backpressure, drain, and reset on
the thread that first decodes a packet.

Decoded NV12 samples are converted to tightly packed BGRA32 with an opaque alpha channel. Every frame
is validated against width, height, stride, and exact byte count before delivery through
`IDecodedVideoFrameSink`. Temporary decoded pixel storage is zeroed after the synchronous sink returns.
The implementation handles transform output ownership, delayed frames, and output stream changes.

The independent C ABI/runtime oracle and Pascal binding test both activate the encoder and decoder
MFTs. No additional redistributable DLL is introduced; the decoder is supplied by Windows Media
Foundation.

## Verification and next increment

An automated encode/decode test sends twelve synthetic 320x240 BGRA frames through the real software
encoder and decoder and receives twelve validated BGRA frames. A second end-to-end test includes the
video framer, incremental receive parser, stream validator, and decoder pipeline before producing the
same twelve frames. Reset and drain lifecycles are covered.

The next increment is a thread-safe latest-frame handoff and a Lazarus renderer. After that, the
capture/encode/network/decode/render lifecycle can be wired into the GUI and exercised by the next
manual two-peer gate.
