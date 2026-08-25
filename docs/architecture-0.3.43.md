# LetsAssist 0.3.43 architecture

Version `0.3.43` retains opaque assistant-preview cursor composition from
[0.3.42](architecture-0.3.42.md) and corrects the independent cursor overlay on the assisted monitor.

The receiver previously drew a transported system cursor directly into a generic static layered
window. Windows remained free to repaint that window through the static control procedure, which
could erase the thin monochrome I-beam even though the same cursor state was visible in the assistant
preview. The overlay now owns a custom Windows class and handles `WM_PAINT` itself. Every invalidation
first clears the surface to the transparency color key and then redraws the current cursor.

The overlay remains topmost, non-activating, absent from Alt+Tab, transparent to input, and excluded
from desktop capture. Its lifetime, selected-monitor coordinates, hotspot mapping, control revocation,
and session cleanup are unchanged. A Windows surface regression renders every advertised cursor,
including the I-beam, and verifies that visible pixels exist without producing an opaque rectangle.

No common input, session, video, transport, or protocol field changes beyond exact patch-version
negotiation.
