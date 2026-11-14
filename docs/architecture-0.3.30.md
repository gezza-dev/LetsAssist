# LetsAssist 0.3.30 architecture

Version `0.3.30` retains measured session rates from
[0.3.29](architecture-0.3.29.md) and adds congestion-aware capture pacing before the encoder.

The platform-neutral desktop-change sink observes pending video bytes through the existing abstract
callback. Clear, elevated, and severe levels use hysteresis. A clear active stream requests a 100 ms
capture interval. At 64 KiB pending it requests at least 200 ms, and at 112 KiB it requests at least
500 ms. Severe recovers to elevated only below 64 KiB; elevated recovers to clear only below 32 KiB.
The pre-existing 128 KiB backpressure limit remains the final guard and can still discard a capture.

Activity and congestion policies compose by selecting the slower interval. An idle desktop therefore
remains at 500 ms regardless of network level. Telemetry reports the congestion level independently
from activity state, pending bytes, and backpressure drops. Tests drive every transition and recovery
threshold without requiring an artificially impaired LAN.

This increment reduces work entering the encoder but does not reconfigure Media Foundation bitrate
midstream. No transport-specific type enters the common video unit, and no application-protocol
message or payload changes beyond exact patch-version negotiation.
