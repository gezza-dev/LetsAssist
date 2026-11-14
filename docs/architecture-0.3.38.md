# LetsAssist 0.3.38 architecture

Version `0.3.38` retains automatic video recovery from
[0.3.37](architecture-0.3.37.md) and adds transport-independent resolution adaptation.

The existing bitrate controller remains the only component that interprets QUIC backlog and dropped
captures. When its selected bitrate crosses bounded thresholds, a separate controller chooses one of
three maximum-resolution tiers: 100%, 75%, or 50% of the selected profile. Dimensions remain aligned
to 16 pixels. Hysteresis requires at least 85% of profile bitrate to return from 75% to full resolution
and at least 55% to return from 50% to 75%, preventing rapid oscillation.

The adaptive encoding pipeline applies a requested limit between frames. It resets Media Foundation,
preserves the current bitrate and frame rate, sends a new video configuration, and then sends the
fresh encoder key frame through the existing reliable QUIC video stream. No application-protocol
message or Windows dependency is added to the common video policy.

Telemetry and the sender session summary count resolution reconfigurations separately from bitrate
and key-frame reconfigurations. Automated tests cover tier transitions, hysteresis, aligned limits,
aspect-preserving scaling, configuration sequencing, and key-frame production.
