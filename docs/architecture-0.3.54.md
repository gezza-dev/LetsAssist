# LetsAssist 0.3.54 architecture

Version `0.3.54` retains the transport, security, session, capture, cursor, and dedicated remote-window
boundaries from [0.3.53](architecture-0.3.53.md). It corrects the two defects found in that baseline's
manual peer test.

When test mode is enabled, the assistant requests remote control immediately after the authenticated
session enters `Ready`. The receiver's existing test-mode policy grants that authenticated request.
The dedicated window independently represents control as unavailable, requestable, pending, or active;
its single button can therefore request or stop control without returning to the diagnostic window.
Production mode retains explicit local consent and explicit control authorization.

The selectable video ceilings are now Quality at 2560x1440 and 8 Mbit/s, Balanced at 1920x1200 and
5 Mbit/s, and Data saver at 1280x720 and 2 Mbit/s. All retain their existing 10/10/5 active FPS limits,
idle-frame filtering, congestion pacing, bitrate adaptation, resolution adaptation, backpressure, and
key-frame recovery. A 2304x1440 16:10 source therefore enters Balanced at 1920x1200 instead of
1152x720, substantially reducing irreversible upscaling in a maximized or full-screen assistant view.
Automated coverage locks that exact scaling case and all three profile configurations.
