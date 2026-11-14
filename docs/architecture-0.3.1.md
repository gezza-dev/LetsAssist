# LetsAssist 0.3.1 architecture

Version `0.3.1` is a corrective test baseline after the first two-peer `0.3.0` video attempt reached
`Ready` without displaying a frame and coincided with an RDP resolution change.

The capture code contains no API that changes display modes. To avoid Desktop Duplication and remote
display-driver interaction, `CreateWindowsScreenCapture` now selects the read-only GDI backend
directly when Windows reports `SM_REMOTESESSION`. On local sessions it still prefers Desktop
Duplication, but switches to GDI after a startup/runtime error or three consecutive unavailable
frames. A ten-second production watchdog disconnects with a diagnostic error if no frame is produced.

Video readiness is retained in the session controller instead of depending only on GUI event timing.
The receiver cannot open the video stream until the authenticated assistant has sent
`VIDEO_RECEIVE_READY`. The GUI logs the capture backend used for the first encoded frame and the
dimensions of the first displayed remote frame.

For faster private testing, the receiver displays a nine-digit temporary support ID and enables a
visible automatic-consent checkbox by default. Clearing it restores manual Accept/Reject. These are
test conveniences with weaker security and must not become public-release defaults.

All other module boundaries and media isolation rules remain as documented in
[architecture 0.3.0](architecture-0.3.0.md).
