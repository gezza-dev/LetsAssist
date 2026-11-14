# Viewer aspect ratio and log-window bounds — 0.3.212

In windowed mode, the remote viewer previously accepted arbitrary proportions,
leaving empty areas beside a proportionally scaled desktop. The diagnostics
window could also exceed the visible monitor at large DPI settings.

## Viewer

Fit the video area to the received desktop's aspect ratio, accounting for the
status bar and native window frame. Apply the fit when dimensions first arrive
or change, when showing the viewer, after programmatic resizing, and when
returning from fullscreen. Unchanged video frames do not resize the window.
The ordinary maximize action produces the largest proportional window that
fits the monitor work area. Fullscreen continues to use the full monitor.

A Windows common-controls subclass handles WM_SIZING for all eight edges and
corners, adjusting the proposed native rectangle during the drag. The subclass
is installed and removed with each handle creation/destruction, including
fullscreen handle recreation. The existing presenter resize timer remains.
A coalesced deferred fit avoids using intermediate LCL client dimensions during
resize notifications. Pending callbacks are removed when the form is destroyed.

## Log console

Clamp the complete native window rectangle to its current monitor's work area,
including title bar and borders and excluding the taskbar. Check at show time
and after bounds/DPI changes. Changes are coalesced and guarded against recursive
layout. The existing filling memo and its margins remain inside the client area.
The sweep only changes window geometry, not monitor resolution or DPI settings.

## Verification

Native GUI tests cover 16:9, 16:10, portrait and ultrawide video, all eight native
sizing proposals, actual Windows resize, unchanged frames, maximize, fullscreen
return and the complete outer frame fitting the work area. A geometry probe
covers a secondary monitor with negative coordinates and scaled chrome.

Log-layout tests deliberately oversize and misplace the console, compare its
native outer rectangle with the monitor work area, simulate DPI layout changes,
and retain the checks that the memo border stays inside its host.
Evidence is under artifacts/window-fit-tests. Physical checks remain necessary
on the 4K TV at 300% and the user's other display settings.

This version includes the diagnostic transfer improvements from 0.3.211.
The previous runtime is saved under
artifacts/checkpoints/before-window-fit-0.3.211, with source tag
codex/pre-window-fit-0.3.211-20260908. No GitHub publication is included.

Full fresh scripts/test.ps1 passed: core, GUI, real QUIC, capture, video, input and cryptography. Physical acceptance remains pending.
