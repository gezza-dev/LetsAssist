# LetsAssist 0.3.56 architecture

Version `0.3.56` adds authenticated assistant-to-receiver video feedback while preserving the existing
QUIC media stream, H.264 framing, latest-frame encoder worker, and input boundaries.

Every five-second assistant telemetry sample sends `VIDEO_RECEIVER_FEEDBACK` over the authenticated
control stream. The fixed-size feedback record reports presentation-queue latency, decoded/displayed
frame rates, stale decoded-frame replacements since the previous report, and a bounded receiver CPU
indicator. The receiver combines this signal with its QUIC pending-byte congestion state. Local
latest-frame encoder replacements are deliberately excluded from resolution decisions: they indicate
sender processing pressure rather than insufficient transport throughput.

Bitrate adapts first. Resolution can move between full, 75%, and 50% only for severe transport pressure
or non-clear receiver feedback; configuration changes remain frame-boundary H.264 reconfigurations and
therefore produce a fresh configuration and key frame. Quality is the default LAN profile, preserving a
2304x1440 desktop without the former initial 1920x1200 downscale.

The dedicated assistant window now refreshes cursor state from the native Windows cursor position in
addition to LCL mouse events. It suppresses the local cursor only inside the rendered remote image while
control is active, preserving normal cursors over toolbars and letterbox/pillarbox margins.
