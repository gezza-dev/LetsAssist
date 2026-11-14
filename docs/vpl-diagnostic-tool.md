# Intel VPL diagnostic v4

Build: scripts/build-vpl-diagnostics.ps1. Output: artifacts/LetsAssist-VPL-Diagnostics-v4.zip.
Pinned headers674d015bcb294bc39fa276e99a652ea045423e82; system dispatcher/runtime
only. Seven explicit package files, no Reports/handoffs or Intel DLLs. Production217 unchanged.

## Focused matrix

Six HEVC VBR4K runs: continuous/complex x default/qp51/framecap. Buffer250KB,
five300-frame phases2/4/1/4/1Mbps, VBR maximum125%target.1500frames,30fps nominal.
Continuous uses global frame index for7px horizontal/11px vertical translations
of the toroidal synthetic texture. It never resets the translation at a phase
boundary. Complex retains v3's60-frame sawtooth motion and logs scene_cut_frame.
Both use the same texture and speed between cuts. Content necessarily differs
across phases in continuous mode; cross-profile inputs remain deterministic.

All profiles attach CodingOption2 so default readback is available. qp51 requests
MaxQPI/P/B51; zero minimum remains automatic. This is a ceiling, not forced QP
or measured actual frame QP. Default may already be51. framecap adds fixed
MaxFrameSize33334 bytes (approximately8 times a1Mbps/30fps average frame).
This is a burst experiment, not a1Mbps transport guarantee or quality recommendation.
Intel documents MaxFrameSize as a VBR control with possible overshoots.

Initial Query and each reset Query use independent extension output storage.
Requested, queried and accepted CodingOption2 fields are logged separately.
Negative API status stops the child, warnings/adjustments remain visible.
A zero accepted MaxFrameSize means no active limit and is distinguishable from
zero violations. packets_over_accepted_frame_cap compares raw packet size to the
accepted nonzero value, assuming the existing one-packet-per-frame probe accounting.
Snapshot controls are also recorded before/after each Reset.

## Retained validation

Raw streams remain unchanged; suffix zero counts are observational, not a NAL
normalizer or pure VCL measure.500ms timestamp windows and phase byte totals
must reconcile. All successful streams are fully decoded: frame count, visible
dimensions and drain, not pixel equivalence, objective quality or real-network latency.
IDR counts are runtime metadata. CPU NV12, AsyncDepth1, HRDoff, GOP1800/refdist1.
Drain before reset; no fallback rebuild. Native deadline180s; child watchdog240s.
Fixture bounds64MiB/16MiB per packet; decode helper2048frames maximum.

CLI: VplProbe.exe hevc 3840 2160 output.hevcprobe 250 vbr continuous default.
Actual arguments: codec width height output_path buffer_KB mode scene controls.
Legacy simple/complex and cbr CLI inputs remain supported; wrapper focuses on VBR4K.

References:
- Pinned api/vpl/mfxstructures.h: mfxExtCodingOption2 MaxFrameSize and QP semantics.
- https://intel.github.io/libvpl/latest/API_ref/VPL_structs_encode.html
- https://intel.github.io/libvpl/latest/appendix/VPL_apnds_c.html

Local validation2026-09-08: six encode/full1500-frame decode cases completed,600windows reconcile and sixfixturehashes match. Continuous default lowphases~1.075/1.076Mbps versus cuts~2.281/2.277Mbps. QP51 matches default readback and output. Framecap33334 accepted but exceeded12times continuous/83times cuts; initialframe363423bytes continuous, max454204bytes cuts. No hard cap claim. Zero scene cuts continuous/24marked cuts complex verified. Invalid control rejected, production217hashes unchanged. ZIP sevenentries/hashes/PSsyntax checked.
