# Intel VPL diagnostic v3

Build: scripts/build-vpl-diagnostics.ps1. Package: artifacts/LetsAssist-VPL-Diagnostics-v3.zip.
Uses pinned Intel libvpl headers at 674d015bcb294bc39fa276e99a652ea045423e82,
static g++ runtime, dynamic System32/libvpl.dll. No driver or SDK installation.
The seven-file package is explicit; no Reports, private handoffs or Intel DLLs.
Production LetsAssist 0.3.217 remains unchanged.

## Matrix and inputs

Eight HEVC runs: 1080p/4K x CBR/VBR x simple/complex scene, requested buffer250KB.
1500 frames, five300-frame phases, target2/4/1/4/1Mbps. VBR MaxKbps follows
1.25xTargetKbps; CBR keeps v2's configuration. Both requested and actual target,
maximum, buffer, delay, multiplier, profile/level and GOP parameters are recorded.
VBR MaxKbps is not asserted as a per-frame or per-half-second ceiling.

Simple scene matches v2. Complex scene scrolls a deterministic dense luma texture
of pseudo-glyphs and gradients, with neutral chroma. Its60-frame motion cycle
repeats five times per phase; inputs are identical across rate modes and phases.
It is a synthetic stress scene, not a real desktop quality benchmark.

CPU NV12, AsyncDepth1, GOP1800, reference distance1, HRDoff. Drain precedes each
Query/Reset with StartNewSequenceOFF. Query extensions use separate output storage.
Adjusted targets are logged; unsupported configurations stop without rebuilding.
The native internal deadline is180 seconds; parent watchdog240 per child.

## Measurements and limitations

All original encoded bytes are preserved. Each output packet's contiguous zero
suffix is counted independently of NAL parsing. Report fields include total,
trailing_zero_bytes, retained_bytes, settled_retained_bps and max_retained_packet_bytes.
Half-second timestamp windows carry raw, trailing-zero and retained rates; sums
must reconcile exactly. Retained means raw minus suffix zeros, not pure picture
payload: headers, other NAL data and any internal padding remain included.
No padding stripping or arbitrary zero-byte removal is performed.

This addresses v2 GEEKOM's large zero tails: previous raw-rate tracking mostly
measured padding for the simple synthetic scene. CBR/VBR and complex-content
comparison must be assessed separately from visual fidelity and transport latency.

Full original streams are decoded through Media Foundation in isolated children.
Validation covers frame count, visible dimensions and drain; not pixel equivalence,
quality, actual GPU decoder use or zero-copy. Fixture bounds:64MiB total,16MiB
per packet,2048 packets decoder maximum. Over-limit output stops explicitly.
IDR counts are VPL metadata. Steady-clock reset microseconds exclude logging,
drain and synchronization. Window rates use nominal media timestamps, not network.

The H264 CLI option remains available but H264 is outside the v3 wrapper matrix.
Usage: VplProbe.exe hevc 1920 1080 output.hevcprobe 250 cbr|vbr simple|complex.
Reports are UTF8. Missing runtime/decoder is reported, never installed automatically.

References:
- https://intel.github.io/libvpl/latest/architecture/VPL_encoding.html
- https://intel.github.io/libvpl/latest/appendix/VPL_apnds_c.html
- https://intel.github.io/libvpl/latest/API_ref/VPL_structs_encode.html
- https://www.itu.int/rec/T-REC-H.265

Local validation (2026-09-08): eight encodes and eight full1500-frame decodes passed; all800 windows reconcile raw/zero/retained byte counts, fixture hashes match. Simple VBR has no suffix padding locally (~20kbps1080,33-48kbps4K). Complex4K exceeds low targets in both modes (~2.28Mbps at1Mbps target); decoder success does not mean bitrate-control acceptance. Invalid mode/scene rejected. Package entries verified against built files. Production217 hashes unchanged.
