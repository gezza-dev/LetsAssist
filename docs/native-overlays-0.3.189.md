# Native overlays and indicator layout — 0.3.189

The assisted-screen session indicator used a fixed 360 x 28 rectangle for both
captions, independently of font metrics and display scale. It now measures its
caption using the same DPI-aware Windows desktop font and drawing flags used to
paint it. Horizontal and vertical padding surround the complete text. The native
window explicitly paints its full white background, black border and black text.
If the available screen width requires wrapping, the measured height grows.
Font/settings and window DPI changes invalidate the cached layout; the primary
screen remains the positioning target, as before. Window capture exclusion,
230/255 opacity, topmost status and non-activating behavior are retained.

Both native overlays previously called SetWindowPos on every UI tick, repeatedly
moving themselves to the head of the topmost group. A shared placement helper now
compares the actual Windows rectangle, visibility and topmost style before making
any mutation. Repeated identical calls do nothing. Movement/size changes preserve
Z order when already topmost; an externally hidden, moved or demoted window is
restored. This keeps both overlays in the topmost band without continually moving
them ahead of each other. A different topmost application can still cover an
overlay; this change does not attempt to monopolize Z order.

Cursor shape and size changes repaint; position/hotspot/target-region changes
still apply, including negative monitor coordinates. Hide/show and destruction
continue to remove the native windows. These changes do not alter video pacing,
codec, bitrate policy, frame admission or watchdog thresholds.

## Validation

`WindowsOverlayTests` enables per-monitor V2 awareness and checks both captions at
96, 120, 144, 192, 240 and 288 DPI (100–300%). Tests independently measure the text,
check rendered padding and right-half ink, and check wrapping in a narrow layout.
Native window observation verifies that 100 alternating, unchanged indicator and
cursor updates cause zero WM_WINDOWPOSCHANGING, WM_PAINT or WM_SETTEXT messages.
Real transitions cover caption/font settings, centering, focus, hidden windows,
external geometry/topmost changes, cursor position/shape/size/hotspot/region and
teardown. Thirty indicator lifetimes with font replacement leave no GDI leak.
These tests are part of scripts/build-input.ps1 and scripts/test-input.ps1, and
therefore scripts/test.ps1. Explicit DPI font tests do not simulate physically
moving a window between monitors or changing Windows display settings.

## Physical acceptance

Run 0.3.189 on both peers, once both changes have been installed. On the GEEKOM,
verify that the whole indicator caption fits its background at the usual 4K
resolution/display scale, including both session/control states when available.
Repeat in windowed and full-screen viewer modes: park the pointer and leave an
unanimated desktop for 60 seconds, move only the pointer for 10 seconds, then drag
a window for 20 seconds. Check cursor shape changes and that the indicator goes
away when the session ends. Inspect DXGI metadata, sender activity, watchdog and
video flow logs together. If practical, also check changing display scale while
the session is active and restore the user's original setting afterwards.

The previous quiet dirty-rectangle coordinates came from a fixed-width indicator;
its new dimensions and scaled top margin change those coordinates. Do not use the
old (1740, 8) location as an invariant. A lower idle capture rate is a hypothesis
to validate on the assisted machine, not a result established by local tests.
Other desktop animations, blinking carets or system cursors can still generate
updates, and protected-content flags do not identify a particular window.

## References

- [Window positioning and topmost semantics](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-setwindowpos)
- [DPI-aware system font metrics](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-systemparametersinfofordpi)

Full scripts/test.ps1 passed for 0.3.189, including application startup, native
and LCL input/presentation checks, DXGI capture/activity, GPU preparation, hardware
and software H.264, static delivery/watchdog, networking and crypto. Evidence is
local at artifacts/overlay-tests/acceptance-0.3.189.log. A rendered six-scale
preview was inspected at artifacts/overlay-tests/indicator-preview-0.3.189.png;
both captions have intact text and surrounding white margins at every scale.
This is an off-screen render of the production painting function, not a screenshot
from the assisted GEEKOM.
