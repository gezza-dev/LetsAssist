# LetsAssist 0.3.57 architecture

Version `0.3.57` corrects the quality and cursor-size regressions found in the physical Windows 10 to
Windows 11 test of `0.3.56`.

The sender continues to adapt bitrate from QUIC backlog, encoder health, and authenticated assistant
feedback. Replaced decoded frames are now treated as normal latest-frame presentation unless they are
coupled with a measurable display queue. Resolution reduction requires severe QUIC pressure and severe
assistant display pressure at the same time. A quiet desktop or a low decoded frame rate therefore
cannot move the Quality profile from the source dimensions to 75% or 50% tiers.

If confirmed end-to-end pressure still requires a smaller encoded frame, the portable encoder boundary
uses bilinear BGRA resampling instead of nearest-neighbour sampling. The existing proportional assistant
surface continues to fit the complete decoded frame inside the available client area, with letterbox or
pillarbox margins when the window and assisted desktop have different aspect ratios.

Remote cursor state now carries the cursor's native pixel width, height, and hotspot read on the sending
peer. Both assistant-side composition and the capture-excluded assisted-screen overlay render the common
cursor shape at those transmitted dimensions. Per-monitor DPI on the receiving PC no longer determines
the apparent size of the transported cursor.

