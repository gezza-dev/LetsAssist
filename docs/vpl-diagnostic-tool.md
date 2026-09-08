# Standalone Intel VPL reset diagnostic v2

Build with scripts/build-vpl-diagnostics.ps1 (PowerShell process execution-policy
bypass may be needed). Uses g++ and pinned official Intel libvpl headers, revision
674d015bcb294bc39fa276e99a652ea045423e82. Header source stays in ignored artifacts;
the MIT license is included in the binary package. No dispatcher/runtime DLL is
shipped or installed. The executable dynamically loads System32/libvpl.dll.

The dispatcher filters for Intel vendor, hardware implementation and requested
encoder codec, then creates the first matching session. Reports API version and
every status. It does not claim all Intel devices support these parameters.

For each codec (HEVC/AVC) and resolution (1080p/4K), the tool uses CPU NV12,
AsyncDepth=1, CBR 2 Mbps, GOP reference distance 1, GOP length 1800 and HRD off.
The GOP must exceed 1500 frames to avoid confusing periodic IDRs with resets.
It reads back the accepted configuration and requires HRD off/no B-frame pattern.
Eight owned surfaces outlive session cleanup, including error exits.

Five 300-frame phases use continuous 90 kHz timestamps and repeating synthetic
striped-rectangle motion. The encoder is drained before each reset. GetVideoParam
recovers the current parameters, Query tests StartNewSequence OFF, then Reset
requests 4, 1, 4, then 1 Mbps without closing the encoder. Rejected query/reset
ends the probe; no fallback rebuild hides that failure.

Each codec/resolution runs with requested buffers of 1000 and 250 KB (eight
streams). Snapshots before Init and before/after Query and Reset include target,
maximum bitrate, buffer size, initial delay, BRC multiplier, rate control,
profile, level, GOP and async depth. Query output uses independent extension
storage so it cannot overwrite the input options. Reset still receives the
requested configuration; GetVideoParam records what the driver actually accepts.
Positive warnings and target adjustments remain visible but do not abort the
test if CBR, HRD off, a nonzero bitrate and the requested GOP structure remain.

Reports include API status, 300 output packets per phase, drain time, steady-clock
Reset microseconds, maximum packet bytes and rate over the last eight nominal
seconds. Twenty half-second windows per phase report bps and packet count using
output timestamps. This is nominal encoded media rate, not network throughput.
Reset time excludes drain/synchronization and is not end-to-end latency.
IDR counts use runtime FrameType metadata, not independent NAL parsing.

Each successful stream is saved as bounded HEVCPRB1 fixture and decoded by the
installed Media Foundation decoder in a separate process. decode-stream accepts
up to 2048 packets/64 MiB and validates output dimensions and total frame count.
It does not compare all pixels or measure decoded quality/GPU acceleration.
The old eight-frame quadrant test retains its original limits/validation.

Run-VPL-Diagnostics.cmd invokes the wrapper. Every owned child has a 240-second
watchdog; JSON-lines checkpoints survive failures. Missing system VPL or decoder
is reported rather than installed automatically. Report folders include only
machine metadata and synthetic streams, not screen captures or credentials.

Package explicitly: VplProbe.exe, HevcProbe.exe, H264ControlProbe.exe,
Run-VPL-Diagnostics.ps1/.cmd, README.txt and Intel-VPL-LICENSE.txt. Never package
Reports or private handoffs. Production 0.3.217 is unchanged.

Historical v1 validation (8 September 2026): four encode/reset probes and four complete
900-frame decoder probes succeeded. HEVC Query/Reset return MFX_ERR_NONE;
H.264 returns warning 5 (MFX_WRN_INCOMPATIBLE_VIDEO_PARAM), with the requested
targets read back and effective bitrate changes. The adjusted H.264 parameters
need further inspection before production integration. All four runs report
one initial IDR and none in the later phases. A preliminary GOP=600 run produced
a periodic AVC IDR; the final GOP=1800 run removes that test confound.

References:
- https://intel.github.io/libvpl/latest/appendix/VPL_apnds_c.html
- https://intel.github.io/libvpl/latest/API_ref/VPL_structs_encode.html#mfxExtEncoderResetOption
- https://intel.github.io/libvpl/latest/API_ref/VPL_func_vid_encode.html
- https://github.com/intel/libvpl

V2 local validation (8 September 2026): all eight 1500-frame encodes and all
eight full decodes passed. All 800 half-second windows reconcile with phase
byte/packet totals; fixture hashes match. All streams report IDR counts
1/0/0/0/0. HEVC at 250 KB settles near 2/4/1/4/1 Mbps (4K low phases ~0.94 Mbps),
versus ~0.74-0.75 Mbps low phases at 1000 KB. The driver also changes initial
delay from 500 to 125 KB, so this comparison includes that coupled adjustment.
These are assistant-machine results, not evidence of GEEKOM behavior.
Invalid buffer/dimensions are rejected. Production runtime hashes are unchanged.
