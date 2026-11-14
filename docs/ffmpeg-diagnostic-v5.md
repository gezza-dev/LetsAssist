# FFmpeg/QSV Diagnostics v5: common codec backend comparison

Standalone Windows x64 diagnostic; no production or transport changes.
Build: scripts/build-ffmpeg-diagnostics.ps1.
Package: artifacts/LetsAssist-FFmpeg-Diagnostics-v5.zip.

## Matrix and scope

24 cases: HEVC QSV (qsv-cpu), H.264 QSV (h264-qsv), and software H.264
(libx264, ABR and CBR-style VBV), each at 1920x1080 and 3840x2160, with continuous synthetic scroll,
60-frame cyclic scene jumps, and continuous scroll plus IDRs at 150/750.
Every case encodes 1500 frames in five phases targeting 2/4/1/4/1 Mbps,
nominal 30 fps, BRC/VBV 250 KB, max rate125% (100% for x264-cbr), initial buffer50%.
Preset veryfast for all implementations is not a quality-equivalent comparison.
QSV explicitly requests low_power1, async_depth1, no B/adaptive frames, and
independent output allocation8MiB. HEVC GPB off is a request, not a guarantee.
No LowDelayBRC or frame caps are requested.
x264 uses ABR or CBR-style VBV, zerolatency, four requested threads, scenecut0, repeated headers
and forced IDR for explicit recovery. H.264 High, HEVC Main, 8-bit4:2:0.

Input is unchanged from v4: grayscale pseudo-glyph texture, continuous motion
or marked discontinuity by the known 60-frame cycle. This is not color/text
readability or a measured network session. No uniform preset-quality claim.
Both 1080p and 4K are included to expose CPU fallback feasibility.

## Measurements and validation

Existing packet accounting, hash, phase/500ms windows, 100/500ms rolling bursts,
dense luma SSE/PSNR and edge error near keyframes, five paired crop snapshots,
and fresh decoder recovery are retained. Fixture codec3 identifies H.264;
HEVC1 and VP9 2 remain readable. AVC IDR uses Annex B type5; multiple IDR slices
are counted in NAL totals, but random-access expectations count packets.
Decoder checks visible dimensions, frame count, order and pending packets;
B-frame presence is reported separately.

Encode summary adds Windows process CPU time over the encode loop and process
peak working set. CPU time includes synthetic filling, driver/runtime CPU,
logging and fixture writes; it excludes encoder initialization and decoder
processes. Dividing CPU time by elapsed time gives occupied logical cores,
not GPU usage. Unpaced fps and submit-to-packet time are not transport latency.
All errors and failed/partial runs are retained. The wrapper has a330s per-child
watchdog and the encode loop a270s deadline. A slower fallback may legitimately
hit that bound; it must not be reported as functional success.

The patched QSV path exposes the existing8MiB allocation floor to H.264 and
preserves v4 HEVC control/negotiation traces. H.264 shares the four native
GetVideoParam rate readbacks after Reset; HEVC-only CO2/CO3 snapshots are not
claimed for H.264. x264's existing public
reconfiguration calls now log their return status and parameters read via
x264_encoder_parameters. ABR bitrate and VBV changes can produce separate
reconfig events. Immediate readback is BEFORE pending changes are applied; the
patch also logs actual parameters after the next encoded frame, at initial
output and each transition. Validation uses these five applied snapshots.
Neither a zero return nor readback substitutes for actual rate.
No private FFmpeg structure is accessed from the probe.

## Sources, isolation and licensing

FFmpeg commit7ba069f4f11d126f52a740156dbab6476a8a865a, separate source tree
artifacts/ffmpeg-source-v5. Diagnostic patch codec-comparison-v5.patch includes
the v4 modifications, H.264 option and x264 observability.
x264 commit0480cb05fa188d37ae87e8f4fd8f1aea3711f7ee, static8-bit library.
The experimental shared FFmpeg build enables GPL, libx264, H264/HEVC QSV and
software decoders, with static compiler dependencies and system VPL dispatcher.
This Windows diagnostic DLL imports libvpl even for x264; it is intended for
the two Intel test hosts. A production fallback must make hardware runtime
dependencies optional. This package does not validate operation without VPL,
on non-Intel machines, or on Linux/macOS.
Corresponding base source archives plus patch, license texts and build recipes
are bundled. The root software decoder is the unchanged pinned BtbN LGPL build.
See THIRD-PARTY.txt and experiment/BUILD-NOTES.txt. No Intel DLL, handoff,
prior report, production executable or RustDesk source is distributed.
V4 packages and reports remain available; source changes do not overwrite them.

Run the default CMD on GEEKOM after local verification. -Smoke exercises all
24 cases with150 frames; -Engines selects an explicit subset and reports it.

## x264 ABR limitation and added CBR-style cases

The pinned x264 source explicitly limits dynamic average bitrate changes to
CBR (encoder/encoder.c: x264_encoder_reconfig_apply; encoder/ratecontrol.c:
x264_ratecontrol_init_reconfigurable). With initial maxrate125% of target,
parameter readback may change while the internal ABR rate stays at its original
target; the first full local run showed this behavior.
Six additional x264-cbr cases set maxrate=target from initialization and through
all four changes, exercising the supported CBR-style VBV path. All other
settings, input and measurements stay equal. No NAL HRD or filler is requested:
this does not claim constant packet sizes or mandatory traffic at static idle.
Both profiles are retained to expose the limitation instead of hiding it.
Initial eighteen full cases and the six added cases are separately recorded.
## Local validation, 9 September 2026

Full initial eighteen cases: artifacts/ffmpeg-validation/v5 final package check/
Reports/20260909-154522-41d8b236.
Full added six x264-cbr cases from the final binaries:
artifacts/ffmpeg-validation/v5 release check/Reports/20260909-155615-6a8be062.
All24 encodes/full decodes processed1500 frames; all16 fresh decoder recoveries
passed. Validated24 fixture hashes,36000 packets,2400 aligned rate windows,
1632 full-quality samples,704 recovery samples and240 PGM crops. Independently
recounted48 rolling100/500ms maxima and start positions.
Local full decodes had zero B-frames, order violations and pending packets.
Six HEVC fixtures matched corresponding v3 veryfast fixtures byte for byte.
48 native QSV rate-reset readbacks succeeded; twelve x264 runs produced96
successful reconfig calls and60 post-encode applied snapshots.

Windows PowerShell5 default smoke of the final24-case matrix:
artifacts/ffmpeg-validation/v5 release check/Reports/20260909-155949-603031bc,
24 encode/decode150-frame cases plus16 recoveries passed and validated.
Negative non-IDR recovery, invalid engine selection and invalid mode were
rejected. Five production0.3.217 runtime hashes remain unchanged.

On this assistant, continuous4K x264 ABR settled roughly
1.937/1.925/1.292/1.342/1.403 Mbps despite parameter readbacks2/4/1/4/1.
CBR-style gave1.962/2.961/0.998/3.131/1.051 Mbps. It improves adaptation but
does not establish precise target compliance in every phase.
CBR-style first packet78303bytes versus HEVC291103 and H264QSV295397, with
different measured image fidelity: this is not proof of better compression.
Full-loop CPU occupancy was about2.55 logical cores for x264-cbr versus
0.22 HEVC QSV and0.28 H264 QSV. Timing is exploratory, unpaced and includes
concurrent development/audit work; not a controlled performance benchmark.
GEEKOM results remain pending.

The first18-case smoke completed before adding post-encode x264 snapshots.
An intermediate snapshot instrumentation layout error caused abnormal process
exit after encoding and was corrected before both full suites; the failed
evidence is retained locally. The first validator also assumed HEVC-only
control snapshots existed on H264; it now validates H264's actual rate-reset
traces separately. These were diagnostic-development issues, not app failures.

Final ZIP:59072257bytes,26 entries,25 manifest hashes.
SHA256:448D6575C9724E2A5FA0B9B93ED42F2DE5F2C91ECEA0F93AA71CBDCDABB5B545.
The final repack only removes a README trailing blank line and updates its
manifest; tested executables, DLLs and runner are unchanged.
No application integration, driver installation or GitHub push.
