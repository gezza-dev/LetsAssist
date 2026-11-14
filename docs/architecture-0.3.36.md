# LetsAssist 0.3.36 architecture

Version `0.3.36` retains the corrected session summaries from
[0.3.35](architecture-0.3.35.md) and adds authenticated H.264 key-frame recovery.

The assistant sends `VIDEO_KEYFRAME_REQUEST` on the existing authenticated control stream only after
it has announced a ready video decoder. The session layer accepts the request only on a ready
receiver with negotiated screen-capture/view capabilities and after peer video readiness.

The GUI schedules the request across the existing UI event queue. The platform-neutral desktop
change filter forces the next capture through even when its pixels match the previous frame. The
adaptive encoding pipeline then restarts its encoder with the current dimensions, frame rate, and
target bitrate. The existing video framer sends a new configuration message followed by the fresh
encoder key frame on the same reliable QUIC video stream.

Repeated requests before the next capture are coalesced into one restart. Local statistics retain
the request and completed-refresh counts. No Windows dependency is added to a common unit, and no
screen content or encoded payload is written to diagnostics.
