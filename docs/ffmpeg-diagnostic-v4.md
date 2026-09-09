# FFmpeg/QSV Diagnostics v4: keyframe size controls

Superseded by [v5 codec comparison](ffmpeg-diagnostic-v5.md). The v4 package and reports are preserved.

This standalone diagnostic leaves LetsAssist 0.3.217 unchanged. At commit62937ad, build with
`scripts/build-ffmpeg-diagnostics.ps1`; the output is
`artifacts/LetsAssist-FFmpeg-Diagnostics-v4.zip`.

V3 binaries and source artifacts are preserved. V4 uses a separate source tree,
`artifacts/ffmpeg-source-v4`, pinned to FFmpeg commit
`7ba069f4f11d126f52a740156dbab6476a8a865a`. The new
`qsv-diagnostic-output-buffer-v4.patch` includes the previous allocation/error
changes plus native negotiation tracing and independent CO2/CO3 readbacks.
The root BtbN software decoder remains separate from the experimental encoder.

## Test matrix

Both medium and veryfast run these seven profiles, for 14 cases total:

| Profile | Request |
|---|---|
| baseline | Default frame limits and LowDelayBRC |
| icap125 | MaxFrameSizeI = 125,000 bytes |
| icap250 | MaxFrameSizeI = 250,000 bytes |
| lowdelay | LowDelayBRC = ON |
| icap125-lowdelay | MaxFrameSizeI = 125,000 and LowDelayBRC = ON |
| allcap125 | MaxFrameSize = 125,000 bytes |
| allcap125-lowdelay | MaxFrameSize = 125,000 and LowDelayBRC = ON |

Every run uses 3840x2160 continuous synthetic scrolling, explicit low_power=1,
a 250 KB BRC buffer with initial occupancy of 125 KB, an independent 8 MiB output
allocation, async_depth=1, requested GPB off, no adaptive I/B frames, and GOP 1800.
The texture and motion are unchanged from v3. Five 300-frame phases request
2/4/1/4/1 Mbps, with MaxKbps at 125% of each target. IDRs are requested at frames
150 and 750, away from bitrate changes. Caps stay fixed across all phases.

The default covers all profiles. `-Controls` selects a subset and records both
`controlProfiles` and `expectedEncodeRuns`. `-Smoke` uses 30-frame phases and
IDRs at 15/75; it verifies mechanics, not settled rate behavior.

## Why the output allocation is larger

The first local smoke used the v3 allocation of 2 MiB. Veryfast/LowDelayBRC,
including the I-cap combination, failed at frame zero with native SyncOperation
status -5 (insufficient output capacity). Those reports are retained. With 8 MiB,
the same short test produced a 2,245,647-byte first frame without trailing zeros.

All final profiles use the same larger allocation to separate output capacity
from rate-control behavior. It does not increase BRC or prescribe a transmitted
frame budget. The existing 16 MiB per-packet and 128 MiB per-fixture safety limits
remain in place. No packet bytes are edited, trimmed, or silently discarded.

## Requested, negotiated, and observed controls

The patch records actual native extension structures before/after Query, after
Init, and before each Reset. Separate GetVideoParam calls read CO2/CO3 at open
and after resets using their own zeroed structures. These readbacks do not
modify the encoder's active parameters. Negative/missing readbacks are unknown.

The report distinguishes configuration matching from measured cap exceedances.
Requested-I exceedances use IDRs. Accepted-I checks use IDRs, accepted-P checks
use remaining packets in this no-adaptive-intra/GOP-1800 test, and the global
MaxFrameSize applies to every packet. A missing usable cap produces a null
exceedance count, not an assumed zero. Stream success does not establish cap,
bitrate, quality, or latency compliance.

The pinned Intel header `mfxstructures.h` describes MaxFrameSize as best effort,
allowing minor overshoots for quality. An unspecified MaxFrameSizeP may inherit
MaxFrameSizeI; P here includes B pictures. All three limits are read back.
LowDelayBRC affects tolerance in VBR-family modes. Driver efficacy is measured,
not assumed. A 125,000-byte packet represents one second at 1 Mbps before overhead;
this is arithmetic, not a recommended production budget or latency guarantee.

## Quality and recovery

`quality-v4` retains regular 30-frame samples and phase midpoints, adding offsets
0/1/2/3/5/10/15/30 around the first and requested IDRs. Full-frame luma SSE/PSNR
and horizontal reference-edge error describe immediate quality and recovery.
Five central 512x256 PGM crop pairs per full decode retain native pixels. These
are synthetic grayscale measurements, not OCR, real desktop text, or color fidelity.

Two fresh decoder processes start independently at the requested IDRs. Remaining
frames must decode with correct dimensions, counts, and order. Their sampled
quality must match full sequential decoding. B/GPB counts remain separate from
completeness and observed order. This is not a packet-loss/network simulation.
Requested IDRs fall within the settled halves of phases 0/2 intentionally.

Rolling 100/500 ms bursts use nominal 30 fps, not wire throughput. Encoding is
unpaced and timing includes synthetic generation and I/O. Each child has a
330-second watchdog; the encoder has a 270-second internal deadline. Failures
retain their evidence and do not trigger a silent software-encoder fallback.

## Verification

The validator checks fixture hashes, packet/phase/window accounting, dense
sample coverage and PSNR arithmetic, crop geometry, exact requested IDRs, fresh
recovery, native negotiation/snapshot sequence, and recomputed cap exceedances.
The ZIP includes source, patch, build recipes, license texts, and a hash manifest.

Dense sampling intentionally overrepresents keyframe intervals. Compare matched timestamps; an average of these samples is not a uniformly sampled whole-video quality score.

### Local validation, 9 September 2026

The main twelve full profiles completed in
artifacts/ffmpeg-diagnostics-v4/Reports/20260909-135903-a762160d.
The two added global-cap/low-delay profiles completed with the final package under
Windows PowerShell 5 in artifacts/ffmpeg-validation/v4 package check/Reports/20260909-141507-71009817.
All fourteen encodes and full decodes processed 1,500 frames; all 28 fresh decoder
restarts succeeded. Validation checked 14 fixture hashes, 21,000 packets, 1,400
aligned windows, 952 full-decode quality samples, 1,232 recovery samples, 140 PGM
crops, 70 control readbacks, and native negotiation traces. All 56 bitrate-reset
readbacks returned status zero with BRC 250 KB. Both baseline fixtures matched
the corresponding v3 requested-IDR fixtures byte for byte.

Local Query returned MaxFrameSizeI=0 despite correctly submitted I-cap values.
These fixtures match their corresponding no-I-cap profiles. Global 125,000-byte
caps were returned unchanged, but all three IDRs exceeded them. LowDelayBRC alone
enlarged the first IDR to 1,915,889 bytes (medium) or 2,245,647 (veryfast), without
trailing zeros. The global-cap/LowDelayBRC combination avoided those large initial
packets but still exceeded 125,000 bytes: initial packets were 363,433/291,103
bytes and requested IDRs were roughly 264-342 KB. These are observations on this
host, not GEEKOM results or a production-ready rate policy. Viewed medium
baseline/low-delay midpoint crops confirm the sampled quality tradeoff. Timing
is exploratory and includes concurrent read-only audit work.

The final 22-entry ZIP is 38,597,416 bytes, with SHA256
D707EF8773AF215BB6481A28AE0803BE4A4A14CE86EE8748CE37DED71505139E.
All 21 manifest hashes were checked after extraction to a path with spaces.
The final default Windows PowerShell 5 smoke covered all 14 profiles and 28
restarts in artifacts/ffmpeg-validation/v4 package check/Reports/20260909-141737-693687e3.
Fixture/quality/control validation and independent rolling-window recounting
passed. Unknown controls and fresh decoding from a non-IDR were rejected.

The initial 2 MiB smoke failures remain documented separately and were not
overwritten. The main full suite predates only the additive seventh profile and
console summary; the added full subset and final default smoke use the final
binary and wrapper. No diagnostic child process remains. Five approved 0.3.217
runtime hashes are unchanged. The ZIP contains no handoff, report, application
binary, or Intel dispatcher DLL. Nothing was pushed.
