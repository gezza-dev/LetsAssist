# LetsAssist 0.3.31 architecture

Version `0.3.31` retains congestion-aware capture pacing from
[0.3.30](architecture-0.3.30.md) and adds receiver-selected video profiles before a session starts.

The platform-neutral video unit owns the profile names and settings. **Quality** caps the encoded
frame at 1280x720, requests 10 FPS, and targets 3 Mbit/s. **Balanced**, the default, caps the frame at
1280x720, requests 10 FPS, and targets 2 Mbit/s. **Data saver** caps the frame at 1024x576, requests
5 FPS, and targets 750 kbit/s. Aspect ratio is preserved and H.264 dimensions remain aligned to 16.

The selected settings configure capture pacing and the Media Foundation encoder when the receiver
starts sending. The selector is locked during negotiation and an active session. Existing activity
and congestion policies still choose the slowest applicable capture interval, and the 128 KiB hard
backpressure guard remains unchanged.

The existing video configuration record already carries width, height, FPS, and target bitrate to
the assistant, so no new application-protocol message or transport dependency is required.
