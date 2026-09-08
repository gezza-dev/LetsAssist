# Codec probe versus production H.264

Production baseline: 0.3.217. This audit and probe v5 do not change the app.

## Configuration and fallback

WindowsMediaFoundationHardwareH264Encoder configures low latency, no B frames
and GOP through the same shared helper as the probe. It optionally supplies a
D3D11 device manager and GPU NV12 surfaces. The probe uses CPU NV12 buffers.
Production InitializeMediaTypes does not force H.264 Baseline profile; probes
v1-v4 did. The production software encoder sets MF_LOW_LATENCY and GOP, whereas
v1-v4 also invoked the hardware realtime helper. Neither production path
explicitly sets CBR/mean-bitrate CodecAPI at initialization: MF_MT_AVG_BITRATE
sets the initial target on the output media type.

Production probes IsModifiable after BEGIN_STREAMING and START_OF_STREAM.
SetTargetBitrate returns false when that cached capability is unavailable.
The video pipeline then resets/reconfigures the encoder with the requested
target. The hardware converter can survive a bitrate-only reset. Thus failure
to change CodecAPI in place does not imply the app cannot adapt its bitrate.
The standalone probe deliberately never resets at the phase boundaries.

Relevant source: WindowsMediaFoundationH264Encoder.ProbeForcedKeyFrameSupport,
SetTargetBitrate and ApplyPendingBitrate; hardware EnsureInitialized;
LetsAssistVideoEncodingPipeline bitrate reconfiguration branch.

A real local merged session on 8 September records two bitrate changes,
zero dynamic changes and two encoder rebuilds, consistent with this path.
The private session evidence remains under local Logs and is not included here.

There is a separate observability limitation: for a codec advertised as
modifiable, SetTargetBitrate queues the request. The pipeline counts acceptance,
while ApplyPendingBitrate later attempts it on the worker. A later rejection
does not update that cached capability or notify the pipeline. This audit does
not claim that occurred in the examined session and does not modify that path.

## V5 measurement

The long mode leaves H.264 profile unforced and applies only GOP CodecAPI on the
software encoder, matching those aspects of production. Hardware retains the
shared realtime controls. HEVC still selects Main. GPU surfaces, transport,
capture pacing and the production reset fallback are not simulated.

900 frames at nominal 30 fps cover three 10-second phases, with requested rates
2/4/1 Mbps. A striped rectangle moves over a static quadrant background, using
the same repeating motion in each phase. This differs from v3-v4's full-screen
high-frequency texture, so rate changes cannot be attributed solely to profile.

Output sample timestamps assign packet bytes to phases. The report includes
full-phase rate and an eight-second rate excluding the first two seconds.
Missing/out-of-range timestamps are counted separately. These are media-time
rates, not wall-clock encoder throughput. Output buffering, GOP boundaries,
content complexity and missing samples must be considered when interpreting.
No quality-equivalent codec savings or interactive latency claim is supported.
Dynamic streams are not independently decoded by this probe.
