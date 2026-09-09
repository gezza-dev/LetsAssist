LetsAssist FFmpeg/QSV Diagnostics v3 - Windows x64

Extract the entire ZIP, including experiment, to a local folder. Double-click
Run-FFmpeg-Diagnostics.cmd. No installation or administrator access is needed.
Keep the computer awake. Allow about 10-20 minutes on the GEEKOM; slower hardware
may take longer. Wait for the final Report message, then send the Reports folder.

12 HEVC QSV profiles use explicit low_power=1, a 250 KB rate-control buffer,
and a separate 2 MiB output allocation. The allocation is memory capacity, not
bytes transmitted per frame. All encodes use the documented experimental build.
The matrix covers 1080p/4K, medium/veryfast, continuous scrolling/abrupt scene cuts.
Four additional continuous runs request IDRs halfway through phases 0 and 2.
Each run encodes 1500 frames at nominal 30 fps with targets 2/4/1/4/1 Mbps.

Every completed stream is software-decoded by the separate BtbN library.
Requested IDRs must arrive on the requested frame. A fresh decoder starts at each
requested IDR without earlier packets, and must decode the entire remaining stream.
Counts, B/GPB frames and observed order are reported separately. The driver may
keep GPB enabled despite gpb=0; this is not hidden or called zero-B compliance.

Quality: full-frame luma PSNR and absolute error on reference horizontal edges
are sampled every 30 frames and halfway through each phase, using the exact
synthetic reference. Five central 512x256 PGM crop pairs per full decode show
reference/decoded pixels without scaling. The scene has grayscale pseudo-glyphs;
these measures are not color accuracy, OCR readability or a real desktop benchmark.
Recovery metrics are compared with the corresponding full-decode samples.

Packet sizes, nominal 500 ms bursts, timing and native bitrate readback remain
available. Compare quality together with actual bitrate: presets may overshoot.
The input is unpaced and generated in RAM, not captured from the desktop. No
network, zero-copy, real-session latency or frame-rate guarantee is implied.
No packet bytes are removed. VP9 adaptive bitrate remains a separate open issue.

The tool does not change LetsAssist, system codecs, drivers or network settings.
Each child has a 330-second watchdog. Failed tests retain their evidence and the
suite continues. -Smoke uses 150 frames per run; -AdapterIndex selects the GPU.
The experiment uses the system Intel VPL dispatcher; no Intel DLL is bundled.
See THIRD-PARTY.txt and experiment/BUILD-NOTES.txt for sources and licenses.
