LetsAssist HEVC MacBook Diagnostics v1

Extract the entire ZIP to a new folder on the MacBook. Close LetsAssist for
the test, then double-click Run-Diagnostics.cmd. No administrator rights or
installation are required. Keep all three DLLs beside HEVCProbe.exe.

Results are saved in Reports/<date-time>/. Send that entire folder for analysis,
including summary.csv, system.txt, libraries.txt and each FFmpeg diagnostic log.
Some FAIL results are expected: they help identify unsupported configurations.
Each isolated test has a 45-second timeout. Maximum run time is about 6 minutes.

The tool uses the same FFmpeg libraries and private VPL dispatcher as 0.3.227.
It compares low_power=1, 0 and automatic (-1), with the application's HEVC
initialization options, two simplified variants and 2304x1440 native geometry.
An H.264 test provides a control. Successful cases must encode and software
decode 30 synthetic NV12 frames. No screen content is captured or transmitted.
It records OS, CPU, GPU and driver information, plus detailed native FFmpeg logs.
No drivers, application settings or LetsAssist source files are modified.

Memory-input QSV is intentional: it reproduces the application's HEVC startup
probe. Success does not yet validate direct GPU input, sustained real desktop
performance or dynamic bitrate updates. Minimal variants remove optional tuning
but retain the same rate/buffer settings, Main profile and no B-frames.

Exact FFmpeg/x264/VPL source archives, patches and licenses are in sources/,
alongside the diagnostic source and packaging recipe. No private handoff files,
session logs or local test reports are distributed.
