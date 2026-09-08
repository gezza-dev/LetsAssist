# Standalone HEVC diagnostics, tool version 1

Build with `powershell -NoProfile -ExecutionPolicy Bypass -File
scripts/build-hevc-diagnostics.ps1`. Output: `artifacts/hevc-diagnostics`.
The application, its version and its codec negotiation remain unchanged.

Distribute only HevcProbe.exe, the two launch scripts, README.txt and Fixtures.
Do not include Reports or developer test folders: reports contain machine and
driver information. The probe needs Windows x64 and system Media Foundation;
it does not ship an encoder/decoder implementation or require Lazarus on the peer.

Run the CMD launcher on each computer. Each MFT/format is tested in a separate
child process with a 90-second parent watchdog; timeout, abnormal exit and JSON
parse failure are recorded. Collection continues after individual failures.
No network session, screen capture, persistent configuration, installation or
Windows service is created. Only synthetic NV12 frames are submitted to codecs.

The tool reports enumeration metadata, activation, CPU-NV12 format acceptance,
generic ICodecAPI control results, streaming output and drain completion.
Decoder validation requires eight frames with the expected visible dimensions
and four synthetic luma quadrants. Cropped coded surfaces (such as 1088 lines
for a 1080-line visible image) are handled through Media Foundation apertures.
Failure in this CPU-memory probe is not proof that a D3D11-only path cannot work.
Hardware-MFT metadata is not a measurement of decoder GPU acceleration.

The `.hevcprobe` fixture is a bounded private test container: 8-byte signature,
little-endian width/height, sequence-header length/data, packet count and
length-prefixed access-unit samples. The input parser bounds dimensions, file
size and allocations. It is not an application wire format or a public HEVC file.
Included fixtures were generated locally by the Intel HEVC MFT from synthetic
gray quadrants at 1080p and 4K; no desktop content is included. Decoder testing
must still validate them independently. B-frame bitstream conformance, forced
keyframe response, sustained bitrate, D3D11 integration and interactive latency
remain later evaluation steps. “Applied” reports API acceptance, not those proofs.

## Validation on 8 September 2026

- Native HEVC inventory on the assistant exposes two Intel MFT registration
  entries with the same CLSID/hardware URL, not evidence of two physical engines.
  Both entries produce eight samples and drain at 1080p and 4K. No HEVC decoder
  is enumerated for the tested subtype; no HEVC package appears for this user.
- Low-latency/B-frame properties and forced-keyframe API are accepted in these
  probes. A bitrate change is advertised as supported before streaming but is
  not applied by the probe during streaming; this requires further investigation.
- A separately compiled H.264 control build exercises the same streaming,
  fixture and decoder harness. Six encode/decode paths (Intel and software,
  1080p/4K) reconstruct all eight test frames. These are harness checks, not
  evidence of HEVC decoding on this machine. An additional DX12 encoder rejects
  the CPU-format configuration and is reported as such.
- A deliberately sleeping replacement child is terminated by the five-second
  test watchdog and its failure report is retained. An invalid fixture signature
  is rejected before codec activation.
- No changes to the production application or its five runtime files.

Evidence stays local under `artifacts/hevc-diagnostics`,
`artifacts/hevc-harness-selftest` and `artifacts/hevc-watchdog-test`.
GEEKOM execution passed all four Intel encode probes and all six decoder probes
(48 decoded frames), including both bundled assistant-generated streams.
The extension encoder timed out at both resolutions; the DX12 encoder rejected
the CPU-memory output configuration with 0x80041000.

## Probe version 2: bitrate diagnostics

Records ICodecAPI QueryInterface, IsSupported, IsModifiable and GetValue HRESULTs
before media types, after configuration and during streaming. The existing helper
result remains separate. A supported property is also tested with direct SetValue
to 3 Mbps during streaming, followed by readback, even if IsModifiable says false.
This experiment is confined to the standalone tool.

On the assistant, all four Intel encode probes still produce eight packets and
drain. Before streaming, IsModifiable returns S_OK; during streaming it returns
S_FALSE (0x00000001), as does direct SetValue. Readback stays at zero. This does
not establish actual output bitrate or rule out other initialization/rate-control
configurations. The eight static frames cannot measure sustained rate adaptation.
Repeat version 2 on GEEKOM before generalizing to its older driver.

Assistant HEVC extension installation through the official Microsoft Store
product 9NMZLZ57R3T7 failed with 0x803f8001. Decoder verification on this machine
remains pending user resolution of Store installation/licensing.

Update: the user installed extension 2.4.110.0. Six local decoder probes and
four additional probes using GEEKOM v2 streams passed (80 frames total).
GEEKOM v2 confirmed S_FALSE for streaming bitrate changes on all Intel probes.

## Probe version 3: explicit initial bitrate and dynamic sequence

The CMD launcher now selects DynamicOnly. Each unique hardware registration
(CLSID/hardware URL) is tested at 1080p and 4K in three fresh-process modes:
default configuration, explicit 2 Mbps ICodecAPI initialization, and explicit
CBR plus 2 Mbps initialization. Initialization occurs after media types and
before BEGIN_STREAMING. CBR value 0 and its GUID come from Windows SDK codecapi.h.

Each mode submits 180 moving synthetic frames at nominal 30 fps, repeating the
same 60-frame texture sequence three times. At input frame 60 it requests 4 Mbps;
at frame 120 it requests 1 Mbps. No force-keyframe or encoder rebuild occurs at
these boundaries. Processing is not paced to wall clock; average_output_bps uses
the six-second media duration. CPU pattern generation is included in elapsed_ms.

The report records API return codes/readback, aggregate output bytes, packet
sizes in output order, 180 submitted/output samples and drain completion.
Delayed output is not assigned to input phases. The dynamic stream is not saved
or independently decoded, and no interactive latency or picture-quality claim
is made. Static eight-frame encode/decode commands remain available unchanged.
The child watchdog is 90 seconds; the streaming loop deadline is 60 seconds.

Assistant results: all six dynamic tests produced 180 packets and drained.
Initial 2 Mbps and CBR were accepted/read back, but both streaming changes
returned S_FALSE in every mode. Overall rates were 1,811,672 bps at 1080p and
1,989,966 bps at 4K, identical across the three modes at each resolution.
This does not rule out different initialization ordering, other rate control
modes or device-specific APIs. Repeat v3 on GEEKOM before choosing a strategy.

Package v3 explicitly includes only executable, launchers, README and synthetic
fixtures, never Reports. No production session codec or binary is changed.

## Probe version 4: initialization order and H.264 control

Adds cbr-before: CBR and 2 Mbps are set after the shared realtime controls but
before output/input media types. The cbr mode retains v3's after-types ordering.
Both configure before streaming. The six-second moving sequence and bitrate
change requests are identical. Earlier modes remain available on the CLI.

The build emits HevcProbe.exe and H264ControlProbe.exe from the same source,
using separate compiler unit directories. The latter selects H.264 subtype and
Baseline profile rather than HEVC Main; every JSON identifies its codec.
The launcher inventories each codec independently and runs both orderings at
1080p/4K on unique hardware registrations, plus H.264 software encoders as a
control. Encoder indexes belong to their own inventory, never the other codec.
The report also records the executable for failures without native JSON.

No H.264 control result is evidence of HEVC support. These tests evaluate the
specific Media Foundation setup, not all APIs offered by a GPU. Production
codec negotiation and runtime binaries remain unchanged.

The v4 ZIP must include H264ControlProbe.exe in addition to the v3 package
files. Dynamic streams still are not saved or independently decoded; output
packet sizes are not sufficient to prove latency, picture quality or keyframes.

Assistant v4 results: Intel HEVC and Intel H.264 both retain 2 Mbps and return
S_FALSE on the streaming increase/decrease with either initialization order.
The Windows software H.264 encoder accepts both changes (S_OK), reading back
4 Mbps and then 1 Mbps. Thus the harness can exercise a successful dynamic API
change; the Intel result is not specific to HEVC. This does not prove the same
behavior under all hardware MFT configurations or alternative native APIs.

## Probe version 5: production comparison and longer windows

See hevc-production-comparison.md for the source audit and precise differences.
The launcher now selects long: 900 frames, three ten-second phases. The loop
deadline is 180 seconds and the parent watchdog defaults to 240 seconds.
Rates are attributed using output sample timestamps, with separate eight-second
settled windows excluding each phase's first two seconds. Older CLI modes remain.
The default long mode uses production-like H.264 configuration and a moving
striped rectangle rather than the earlier full-screen texture.

Assistant results: six successful long probes, each with 900 packets, 300 per
phase and no unassigned timestamps. Intel H.264 remains near 2 Mbps throughout;
Intel HEVC settles near 2 Mbps too. Software H.264 accepts changes but this scene
uses less than 1 Mbps, so it does not establish tracking of the higher targets.
Two AVC DX12 probes still reject output configuration. Static fixture tests and
production runtime hash verification are separate checks. No app change.
