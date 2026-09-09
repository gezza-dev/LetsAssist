# FFmpeg diagnostic v6: H.264 QSV BitrateLimit

Compare explicit `bitrate_limit=1` and `bitrate_limit=0` before encoder open.
The v5 GEEKOM report showed a 4K native TargetKbps floor of 4265 and initial
BitrateLimit ON. This test isolates whether the deprecated AVC coding option
causes that floor; it does not assume the driver honors OFF.

Twelve matched cases cover 1080p/4K and continuous motion, cyclic scene cuts,
and requested IDR. Each uses five 300-frame phases at 2/4/1/4/1 Mbps,
max bitrate 125%, BRC250KB/initial125KB, low_power1, veryfast, async1, no B frames,
and the same deterministic synthetic input as v5. Output allocation is 8MiB.

Native observations include submitted/Query/Init/reset-input parameters and
independent GetVideoParam observations initially and after each reset.
Every trace includes requested switch, CO2 presence, returned switch,
TargetKbps, MaxKbps, BufferKB, multiplier, and native status.
Native coding option values are 0=unknown, 16=ON, 32=OFF.
Driver refusal/normalization is an experimental result.

The existing validator verifies fixtures, phase/window arithmetic, packet order,
quality sample coverage/math and fresh decoder recovery. v6 additionally checks
all twelve native traces against stderr and five readback stages. Functional
success does not imply requested bitrate, HRD compliance or visual quality.

Build with `scripts/build-ffmpeg-diagnostics-v6.ps1`.
Run `Run-FFmpeg-Diagnostics-v6.cmd` from the extracted ZIP.
The source patch is cumulative from pinned FFmpeg revision
7ba069f4f11d126f52a740156dbab6476a8a865a; source archives, recipes and licenses
are packaged. x264 remains compiled into the shared experimental DLL but
is not exercised by this test. Intel libvpl.dll is a system dependency.
The production application and earlier diagnostic packages are unchanged.

The suite is unpaced and synthetic: it does not measure real network throughput
or end-to-end desktop latency. Sampled grayscale texture quality is not a
substitute for real text/color desktop testing.
