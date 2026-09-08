# Standalone Intel VPL reset diagnostic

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
The GOP must exceed 900 frames to avoid confusing periodic IDRs with resets.
It reads back the accepted configuration and requires HRD off/no B-frame pattern.
Eight owned surfaces outlive session cleanup, including error exits.

Three 300-frame phases use continuous 90 kHz timestamps and repeating synthetic
striped-rectangle motion. The encoder is drained before each reset. GetVideoParam
recovers the current parameters, Query tests StartNewSequence OFF, then Reset
requests 4 Mbps or 1 Mbps without closing the encoder. Rejected query/reset
ends the probe; no fallback rebuild hides that failure.

Reports include API status, target readback, 300 output packets per phase,
drain/reset wall times, bytes and rate over the last eight nominal seconds.
Reset time alone excludes drain/synchronization and is not end-to-end latency;
GetTickCount64 may report 0 ms for operations below its timer resolution.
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

Local validation (8 September 2026): four encode/reset probes and four complete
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
