# LetsAssist 0.3.78 architecture

Version `0.3.78` removes the Lazarus UI timer from the decoded-frame
presentation path. A thread-safe fan-out sink now sends every decoded frame
directly to the presenter's single-slot latest-frame mailbox. The original
latest decoded-frame buffer remains available only as a diagnostic sample and
as the GDI compatibility source. UI stalls can therefore no longer create a
second display queue or periodically reduce the actual presenter frame rate.

The presenter worker is now an interface-owned decoded-frame sink. Session
shutdown first detaches it from the fan-out, then releases the decoder and GUI
references, preventing use-after-free while a decoder callback is in flight.
Software-decoded BGRA frames are copied into the bounded presenter mailbox;
an available D3D11 decoded surface is retained by interface and stays on the
GPU.

F11 and normal-window transitions may recreate the Lazarus child HWND. The UI
publishes the current `PanelVideo` handle to the presenter worker after the
transition. The worker resets only its size-dependent DXGI resources, keeps a
reference to the latest decoded frame, and redraws that cached frame into the
new target. A transient invalid old HWND no longer permanently selects GDI.

Receiver feedback now uses presenter queue age and presenter mailbox
replacements whenever the direct path is attached. Replacements in the GUI
diagnostic mirror are logged separately and do not signal congestion. The
first feedback sample after an HWND rebind is deferred so an F11 transition
cannot cause an unnecessary bitrate or quality reduction.

The capture, H.264 encoding/decoding configuration, authenticated message
layouts, and MsQuic transport behavior are unchanged in this increment.
