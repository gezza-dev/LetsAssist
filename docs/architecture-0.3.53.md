# LetsAssist 0.3.53 architecture

Version `0.3.53` retains the complete Windows 10/11 transport and collaboration behavior from
[0.3.52](architecture-0.3.52.md) and adds an isolated assistant-side remote-session window.

`RemoteSessionForm.pas` owns only presentation state: proportional video display, a compact local
toolbar, windowed/full-screen transitions, and cursor visibility. It forwards mouse, wheel, and key
events to the existing `MainForm` handlers, so authenticated session permission checks, normalized
coordinates, HID mapping, and QUIC messages remain single-sourced. Closing or deactivating this window
releases local input capture but leaves the authenticated session and diagnostic preview running.

The first decoded frame opens the remote window automatically. A user-closed window stays closed on
later frames and cursor updates; double-clicking the diagnostic preview reopens it. Disconnect clears
both rendering surfaces and exits full screen before hiding the remote window.

`ShouldHideLocalPreviewCursor` is a platform-neutral policy layered over the existing proportional
preview mapping. It hides the assistant's local pointer only when remote control is granted and the
pointer lies inside the displayed frame. Letterbox and pillarbox margins retain the normal local
cursor. Automated tests cover active, inactive, margin, and missing-frame states, while the application
startup test verifies that the dedicated form resource and full-screen command are linked and loadable.
