# FFmpeg/QSV Diagnostics v3

Standalone Windows x64 diagnostic; production 0.3.217 is unchanged.
The v2 experiment library patch and pinned FFmpeg source remain unchanged.
Build with scripts/build-ffmpeg-diagnostics.ps1; output is
artifacts/LetsAssist-FFmpeg-Diagnostics-v3.zip. Older v2 artifacts are preserved.

## Matrix

All 12 encodes use the same experimental DLLs, low_power=1, BRC250 KB,
initial occupancy125 KB, output allocation floor2097152 bytes, async_depth1,
GPB requested off, max_b_frames0, VBR target/max ratio1.25.
Each resolution (1920x1080 and3840x2160) and preset (medium/veryfast) has:
continuous scrolling, repeated cuts, continuous scrolling with requested IDRs.
The scene generator is unchanged from v2 and shared with reference reconstruction.
Five300-frame phases request2/4/1/4/1Mbps. Requests for IDR at150 and750
are deliberately separate from rate transitions. Smoke uses30-frame phases,
requests15/75; it validates mechanics, not settled adaptation.

## Measurements

Existing packet timing, per-phase and nominal500ms accounting and native reset
readback are retained. The wrapper additionally scans rolling100/500ms windows
for the largest byte totals, rather than only aligned windows. Neither is a
measurement of network throughput. Output capacity is not transmitted padding.

The decoder regenerates the exact source based on PTS, scene and phase length.
Every30 frames and each phase midpoint it computes full-frame 8-bit luma SSE,
PSNR (null with losslessLuma=true for zero error), and absolute luma error at
reference horizontal edges with adjacent difference>=32. PGM crop pairs512x256
at the center of each midpoint frame allow native-resolution inspection. These
are grayscale pseudo-glyphs, not OCR, real desktop text or color fidelity scores.
No arbitrary PSNR threshold labels the codec good/bad; compare measured bitrate,
quality, timing and bursts together. Metrics are sampled, not every-frame quality.

Keyframes use AV_PICTURE_TYPE_I plus AV_FRAME_FLAG_KEY. The pinned QSV wrapper
maps this to IDR in libavcodec/qsvenc.c. Packet flags and Annex-B IDR NAL19/20
must agree on the exact requested PTS. Two new decoder processes discard earlier
packets and begin at each requested IDR. They must produce all remaining frames
with no errors/order violations; their sampled SSE/edge error must match full
sequential decoding. This is a clean restart test, not packet-loss/network simulation.
B frames, GPB readback and zero-B compliance remain explicit independent results.

Each subprocess has its own watchdog and keeps stdout/stderr even on failure.
The original BtbN software decoder is separate from the patched encoder DLLs.
The experiment depends on system libvpl.dll. No Intel DLL or application binary
is packaged. Source, patch, build recipes, notices and license texts are included.

## Verification

scripts/validate-ffmpeg-diagnostics.ps1 verifies fixture hashes, packet/phase/window
accounting, quality sample coverage and PSNR arithmetic, exact requested IDRs,
complete fresh-decoder recovery, matching recovery metrics and absence of extra
IRAPs. Encoder completeness alone does not establish bitrate or image quality.

In requested-IDR runs the midpoint keyframe belongs to the settled half of its phase; compare their rates/bursts with the paired no-request run, not as steady-state-only measurements. The same unchanged library patch is used throughout v3.

### Local validation, 9 September 2026

Full suite: artifacts/ffmpeg-diagnostics-v3/Reports/20260909-113625-dbc1f314.
12 encodes and12 full decodes of1500 frames,8 fresh-decoder restarts (8400
additional decoded frames), no failures. Validator checked12 fixture hashes,
18000 packets,1200 aligned windows,600 full-decode quality samples,280 recovery
samples,120 PGM crops and eight exact requested IDRs. All48 native reset readbacks
returned status0 and buffer250. B-frame/order/pending counts are zero locally;
GEEKOM GPB behavior must still be measured. Negative recovery from an ordinary
non-IDR fails; invalid quality phase lengths are rejected. Crop pairs were viewed.

Local 4K continuous medium settled1.881/4.152/1.098/3.976/1.099Mbps;
veryfast2.059/4.106/1.456/4.030/1.439Mbps. Abrupt cuts at target1Mbps remain
~2.07Mbps medium and~2.32Mbps veryfast. Functional success is not rate compliance.
Unpaced timing is exploratory; other diagnostic checks ran during the suite.

Final ZIP (22 entries,38586505 bytes) was extracted to a path with spaces and
run with Windows PowerShell5: artifacts/ffmpeg-validation/v3 package smoke/Reports/
20260909-114613-d430bc5d.12 encodes/decodes of150frames and8 restarts passed.
All manifest hashes, crop geometry, quality arithmetic, recovery matching and
rolling100/500ms maxima independently verified. The final wrapper adds rolling
burst summaries absent from the earlier full-run report; all raw packet data
remain available in that report. The final binary additionally bounds quality
phase length before multiplication; valid encoding behavior is unchanged.

The five approved0.3.217 runtime hashes remain unchanged. Nothing was published.
