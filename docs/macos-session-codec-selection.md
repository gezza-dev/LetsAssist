# Session codec policy

The shared controller defaults to H.264 when either peer is macOS x86_64 or
Windows older than Windows 11. The Windows check uses the version/build boundary
(major below 10, or major 10 with build below 22000), rather than testing only
for the Windows 10 name. Other capable peers retain the HEVC preference.

Control actions → Codec appears below Hide desktop wallpaper. It lists only
encoder profiles verified on the assisted peer and supported by the viewer.
macOS includes VideoToolbox hardware H.264/HEVC; the Windows backends can also
provide the already supported H.264 software profiles. Hardware/software labels
refer to the assisted encoder; decoder fallback is independent.

Changing codec retains authentication, the ordered QUIC stream and sequence
numbers. The old worker/callbacks stop before the new configuration boundary;
the new profile is confirmed by its first keyframe. Unavailable profiles, stale
acknowledgements and unauthenticated requests are rejected. Each reconnection
starts with the peer-pair default again.

An older Windows application can still connect but cannot expose the new live
codec menu or advertise its OS classification. Rebuild Windows from this branch
to verify the complete policy and both directions of live switching.
