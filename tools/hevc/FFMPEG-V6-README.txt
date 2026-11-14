LetsAssist FFmpeg Diagnostics v6 - H.264 QSV BitrateLimit ON/OFF

Extract the complete ZIP into a new folder and run Run-FFmpeg-Diagnostics-v6.cmd.
Keep the computer awake. No installation or administrator access is required.
Return the complete Reports folder, including all binary fixtures and stderr logs.
The full suite can take several minutes. A failed case is retained and the suite continues.

12 cases: BitrateLimit ON and OFF, 1920x1080 and 3840x2160, continuous
motion, cyclic scene cuts, and continuous motion with two requested IDRs.
Each case encodes 1,500 synthetic frames with targets 2/4/1/4/1 Mbps.
All other parameters are equal: low_power=1, veryfast, async_depth=1,
no B frames, BRC buffer 250 KB, initial occupancy 125 KB, max rate 125%,
independent diagnostic packet allocation 8 MiB. Tests are unpaced.

Reports contain requested, Query/Init-negotiated and GetVideoParam readback
BitrateLimit, target and maximum bitrate, including all four resets.
Intel coding option values: 0=unknown/default, 16=ON, 32=OFF.
A successful API call does not prove that the requested setting or bitrate
was respected. This deprecated, AVC-specific option may be ignored by drivers.

Full software decoding, sampled luma/edge quality and fresh decoder recovery
are checked. CPU time includes synthetic generation and file/log IO.
This does not measure real desktop quality, network throughput or end-to-end latency.
There is no change to the installed LetsAssist application or its settings.

The experimental FFmpeg DLL is GPL v2 or later and links static x264.
Matching pinned sources, patch, licenses and build recipes are included.
System Intel VPL dispatcher/graphics driver is required, even for the unused
x264 encoder. No Intel DLL is bundled. See THIRD-PARTY.txt and experiment/BUILD-NOTES.txt.
