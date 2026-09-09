LetsAssist FFmpeg Diagnostics v5 - H.264 / HEVC comparison
========================================================
Extract the entire ZIP to a writable folder, then run Run-FFmpeg-Diagnostics.cmd.
Keep the computer awake. Allow approximately 25-45 minutes; slower computers
may take longer. There is no need to start LetsAssist or establish a session.
When finished, send the entire Reports folder. Each run uses a new folder.

24 cases: HEVC Intel QSV, H.264 Intel QSV and H.264 software x264 (ABR and CBR-style VBV), at 1080p/4K.
Each encoder tests continuous motion, repeated scene jumps, and requested IDRs.
Five 300-frame phases request 2/4/1/4/1 Mbps. Max rate is125% except
x264-cbr (100%). No HRD/filler requested; CBR-style is not constant packet size.
x264's dynamic ABR target is limited; the additional CBR-style cases test the
supported dynamic rate-control path. Both are retained for comparison. Veryfast preset for each encoder
is a starting point, NOT equivalent quality or effort across implementations.
LowDelayBRC and frame caps from v4 are not enabled.
All valid streams are decoded independently; requested IDRs are also decoded
from a fresh decoder. Failures and timeouts are retained as diagnostic results.

Reports include packet sizes, rate windows, sampled luma/edge quality, paired
image crops, CPU time, peak process memory and hardware reconfiguration logs.
CPU time covers the encode loop including synthetic image filling and file/log
writes. No network, capture, real desktop text, CPU idle or end-to-end latency
is measured. Presence of an encoder in inventory does not prove usable hardware.
Source images are synthetic grayscale textures, not screenshots.

The experiment subfolder contains a GPL FFmpeg build with x264, pinned source
archives, the diagnostic patch and build recipes. The root contains a separate
unmodified BtbN LGPL decoder build. No Intel dispatcher DLL is bundled.
Nothing is installed and LetsAssist 0.3.217 remains unchanged.

Optional PowerShell:
  .\Run-FFmpeg-Diagnostics.ps1 -Smoke
  .\Run-FFmpeg-Diagnostics.ps1 -Engines x264
Smoke uses 150 frames per case; only the default full test measures settled rate.
