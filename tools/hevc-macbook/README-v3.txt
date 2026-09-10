HEVC Auto Diagnostics v3 - MacBook, GEEKOM and other Windows x64 PCs

Extract the entire ZIP to a NEW folder on EACH computer. Close LetsAssist,
then run Run-Diagnostics.cmd. No administrator rights or installation required.
Keep the ffmpeg folder intact. Results go into Reports/<date-time>/.
Send each complete report folder, identifying which computer produced it.

This diagnostic requests HEVC low_power=-1 (automatic), with no manual retry
using 0 or 1. Detailed FFmpeg logs include reported VDENC mode; summary.csv
also collects these lines. OFF/ON/UNKNOWN must be interpreted with the complete
driver logs, not as a measurement of power consumption.

Six isolated cases, each limited to 60 seconds:
- Memory input 640x360 as a control.
- Direct GPU input at 1920x1080, 2304x1440 and 2560x1440 with GPU decoding.
- Direct GPU input at 2304x1440 and 2560x1440 with software decoding.
These are synthetic frame sizes, regardless of the connected monitor settings.

Every case must encode and decode 90 frames, confirm driver bitrate readback
2 -> 1 -> 4 Mbps, produce the requested IDR at frame45, recover with a fresh
decoder and preserve colors, geometry and timestamps. GPU input requires zero
encoder readback/fallback. Decoder readback for pixel checking is intentional.
The final invalid-input warning is an intentional rejection test after reset.
Timing includes diagnostic checks and is not a desktop/network benchmark.

The bridge and harness are isolated copies of the tested application sources.
Only the diagnostic bridge requests HEVC automatic mode and emits full logs.
Do NOT copy its DLL into LetsAssist. No application source, driver, setting or
system installation is changed. The same verified FFmpeg/VPL libraries are
bundled, with exact sources, patches and licenses in sources/.
No screen content is captured or sent; reports include OS/CPU/GPU/driver data.
