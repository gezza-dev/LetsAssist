# LetsAssist 0.3.33 architecture

Version `0.3.33` retains process resource telemetry from
[0.3.32](architecture-0.3.32.md) and adds bounded automatic bitrate adaptation to the receiver's
screen-video sender.

The common video layer owns the adaptation controller. It starts at the bitrate selected by the
Quality, Balanced, or Data-saver profile. Two consecutive elevated-congestion samples reduce the
current target by 25%; severe congestion or a newly dropped backpressure frame reduces it immediately.
Three consecutive clear samples recover by ten percent of the profile maximum. Values remain between
the profile maximum and a bounded minimum, and the asymmetric thresholds prevent rapid oscillation.

The GUI samples the controller at the existing five-second telemetry interval. A changed target is
requested under a lock and applied by the capture thread before its next frame. The Media Foundation
encoder is reset and configured with the new target while retaining codec, dimensions, and frame
rate. The video framer emits another ordered configuration message on the same reliable QUIC stream;
the receiver reconfigures its decoder before accepting subsequent frames. No codec operation or
Windows dependency enters the transport or protocol-independent policy.

Telemetry reports the applied target and reconfiguration count. Adaptation logs contain only numeric
bitrates, congestion state, and dropped-frame count. Pixel data, encoded payloads, credentials, peer
identity, addresses, input, and clipboard content are not logged.

Deterministic tests cover reduction, recovery, bounds, repeated configuration sequencing, and
thread-safe deferred pipeline reconfiguration. A real Windows Media Foundation test encodes, changes
bitrate midstream, reconfigures the decoder, and confirms that decoded output resumes through end of
stream.
