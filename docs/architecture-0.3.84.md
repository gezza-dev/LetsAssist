# LetsAssist 0.3.84 architecture

Versions 0.3.81 to 0.3.84 removed the residual stuttering seen during
continuous window movement on the Assistito console to Assistente console
path. The work replaced four distinct mechanisms; each is described here
because the earlier diagnosis, which attributed the problem to the capture
pacing controller, turned out to be wrong.

## Decoding no longer runs on the MsQuic receive callback

`TAsyncVideoDecoder` wraps the platform decoder and moves decoding onto a
dedicated FIFO worker. MsQuic delivers stream data on a per-connection worker
thread and releases the peer's flow-control window only when the callback
returns, so decoding a 1440p frame inline delayed acknowledgements for the
whole connection. The Assistito then read its own peer's decode latency as
network congestion: application PING/PONG round trips reached 1.8 seconds on
an otherwise idle LAN, and the bitrate controller walked the encoder down to
its 2 Mbit/s floor for a problem the network did not have.

Ordering is preserved with a single worker because an H.264 stream cannot be
decoded out of order. When the decoder cannot keep up the queue is emptied
rather than grown; the reference chain is then known to be broken, so frames
are skipped until a key frame arrives and one is requested from the peer.

## Queue budgets are expressed in time, not bytes

The congestion watermarks and the backpressure cap are derived from the
current target bitrate and a latency budget (60/120/200 ms, with a 300 ms
drop threshold), bounded by absolute minimums that keep a large key frame
admissible. A fixed byte budget silently becomes a much longer stall once
bitrate adaptation lowers the send rate: the previous 512 KiB cap was half a
second of queue at 8 Mbit/s and two and a half seconds at 2 Mbit/s, so
reducing the bitrate made latency worse. The severe watermark also sat above
the drop threshold and was therefore unreachable.

## Key frames and bitrate changes no longer rebuild the encoder

Both were previously treated as reconfigurations: `Reset` followed by
`Configure`, which joins the encoder worker and reinitialises the Media
Foundation transform, stalling capture for 400 to 500 ms on the capture
thread and emitting a fresh sequence header. They are now applied in place
through `ICodecAPI`:

- `CODECAPI_AVEncVideoForceKeyFrame` applies to the next frame passed to
  `ProcessInput` and resets itself afterwards;
- `CODECAPI_AVEncCommonMeanBitRate` is settable during encoding from Windows 8
  onwards and overrides `MF_MT_AVG_BITRATE`.

Both are required properties for HCK-certified hardware encoders. Support is
probed once on the encoder worker thread, where the transform is stable, and
callers on other threads read the cached answer; when a transform does not
offer the property the previous rebuild path still runs.

## Hardware decoding, and the defect that had made it unusable

The Assistente now creates the decoder with `APreferHardware = True`. Software
decoding of a 2304x1440 desktop cost about 60 ms per frame, capping the
receiver near 13 FPS while the sender produced 20; the surplus overflowed the
decode queue roughly once a second, and each overflow requested a key frame.

Enabling DXVA first required fixing the decoder: on
`MF_E_TRANSFORM_STREAM_CHANGE` it re-ran the full media-type initialisation,
which sets the input type again. `SetInputType` resets the transform and
discards the frames it has already accepted, so a DXVA decoder reported "need
more input" forever and produced nothing while still claiming acceleration was
active. Only the output type is renegotiated now, matching what the hardware
encoder already did. The hardware probe test went from `GPU frames=0; CPU
fallback encoders=2` to `GPU frames=12; CPU fallback encoders=0`.

Decoded presentation times are also carried through from the submitted
packets rather than read back from the transform, which restarts its own
output clock after a reconfiguration and would otherwise send the presenter
backwards in time. This is correct while decode order equals presentation
order, which holds because the encoder disables B-frames.

## Receiver pressure the sender can act on

The receiver feedback carries the highest decode backlog since the previous
report rather than an instantaneous sample, because the queue fills and
drains inside a couple of hundred milliseconds. Frames the decoder discarded
are counted as lost frames in the same message: the queue is capped, so its
age saturates and cannot express how far the sender is outrunning the
receiver, while the discard count can. Feedback is sent every second instead
of every five, since it is a control signal rather than telemetry.

Sustained severe receiver pressure now reaches a 75 ms capture interval. The
previous 55 ms floor is about 18 FPS, which is still more than a machine on
the software decode fallback can absorb.

## Measured result

Assistito, 79.6 seconds of continuous window movement: pacing at 42 ms in 63
samples and 46 ms in 14, no bitrate change, no key-frame request, no encoder
rebuild, 8 latest-frame replacements, full 2304x1440 resolution at 6.7
Mbit/s. Assistente: hardware decoding active, decode cost 0 to 11 ms, no
overflow and no discarded packet, 1611 of 1612 encoded frames decoded and
displayed at about 21 FPS, CPU between 4.5 and 7.6 per cent, application
round trip 15 to 30 ms.

No video or control wire format change was introduced across any of these
versions; the ALPN and negotiated patch advance together so both peers run
the same implementation.
