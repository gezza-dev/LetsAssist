LetsAssist FFmpeg/QSV Diagnostics v2 - Windows x64

Extract the entire ZIP, including the experiment subfolder, to a local folder.
Double-click Run-FFmpeg-Diagnostics.cmd. No installation or administrator access
is needed. Keep the machine awake and let every test finish, including failures.
Allow approximately 10-20 minutes on a small PC. Send the entire Reports folder.

This tool generates synthetic images. It does not capture your desktop, connect
to another peer, change system codecs or modify LetsAssist 0.3.217.

WHAT IS TESTED
12 HEVC QSV encode cases, each with 1500 frames and 2 -> 4 -> 1 -> 4 -> 1 Mbps:
- BtbN original libraries: 250 KB buffer, 1000 KB buffer, and an attempted
  1000 -> 250 KB buffer reset before encoding (locally rejected by the driver).
- Explicit low_power 0/1, medium/veryfast presets with the working 1000 KB buffer.
- D3D11 upload and repeated scene cuts with low_power 1 / veryfast.
- Separate experimental libraries: 250 KB and 1000 KB allocation controls,
  then 250 KB BRC with an independent 2 MiB output allocation.

The experiment libraries contain a documented source patch, not production code.
They add an output allocation option, report native SyncOperation failures and
read back bitrate parameters after reset. Both allocation settings are compared
within the same experimental build. The original BtbN libraries remain separate.
System32/libvpl.dll is required only by the experimental build (already present
on the two machines used for VPL diagnostics). No Intel DLL is installed/bundled.

Every completed stream is decoded with the unchanged FFmpeg software decoder
library and an updated diagnostic harness. Decode completeness, B-frame count,
packet order and decoded output order are separate results. GPB frames are not
automatically treated as corrupt video. GPB=ON despite gpb=0 remains a reported
configuration mismatch. Observed order is not a full reference-list analysis.
The decoder uses one thread so frame-threading does not add pipeline delay.

RESULTS AND LIMITS
Requested low_power/preset/GPB and initial backend readback are retained. Requests
may fail or be adjusted. The tool never silently substitutes a software encoder.
VP9 adaptation remains a separate open issue and is not retested in this matrix.
Input is generated in RAM; D3D11 includes an explicit upload, not zero-copy capture.
Encoding is unpaced. 500 ms bitrate windows use media timestamps, not wire traffic.
Timing includes logging and synthetic workload; no visual-quality comparison or
remote-desktop performance guarantee is implied. No packet bytes are removed.

Each child has a 330-second watchdog and failure does not stop following tests.
PowerShell options: -Smoke (150 frames per test), -AdapterIndex N (default 0),
-TimeoutSeconds N (30..600). Keep the complete report even if cases fail.
Read THIRD-PARTY.txt and experiment/BUILD-NOTES.txt for versions and licenses.
