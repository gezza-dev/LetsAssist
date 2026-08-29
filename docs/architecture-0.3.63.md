# LetsAssist 0.3.63 architecture

Version `0.3.63` retains the GPU video path from `0.3.61` and replaces the assistant-side cursor
position prediction from `0.3.62` with native local Windows cursor presentation.

Once input capture is active inside the proportional remote image, the operating system's actual local
cursor remains visible and the remote cursor overlay is hidden. `MainForm` continues to normalize and
send pointer coordinates to the assisted peer, but no GUI-owned window has to be repositioned to make
the assistant cursor move. The returned remote cursor state selects the corresponding local Windows
system shape, including arrow, I-beam, resize, wait, prohibited, and hand cursors.

Exactly one cursor remains visible: the native cursor during local control, and the returned-state
overlay otherwise. Losing input capture, revoking control, deactivating or closing the window, clearing
video, and ending the session all disable native local presentation and restore the authoritative
remote overlay behavior.

No wire payload changed. H.265/HEVC remains a later negotiated video capability.
