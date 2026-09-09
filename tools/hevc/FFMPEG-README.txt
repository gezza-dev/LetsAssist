LetsAssist FFmpeg/QSV Diagnostics v1 - Windows x64

Extract the entire ZIP to a local folder. Double-click Run-FFmpeg-Diagnostics.cmd.
No installation or administrator access is needed. Keep the machine awake.
The suite may take several minutes. Close other video workloads for comparable timing.
Send the entire timestamped folder under Reports, including failed runs.

Twelve independent encode tests use synthetic scrolling textures, never your desktop:
HEVC QSV CPU input: dynamic 1080p continuous, 4K continuous and scene cuts.
HEVC QSV D3D11 upload: dynamic 4K continuous and scene cuts.
HEVC QSV fixed-rate controls: 4K CPU and D3D11 upload.
Additional 1 MB buffer tests: 4K dynamic CPU continuous/cuts, D3D11 continuous.
Software VP9/libvpx: dynamic 1080p and 4K continuous.
Each successful stream is decoded separately by the FFmpeg software decoder.

Normal runs: 1500 frames, nominal 30 fps, five 300-frame phases.
Dynamic requests: 2 -> 4 -> 1 -> 4 -> 1 Mbps, VBR max = 125% target.
Fixed-rate control: 2 Mbps throughout. Buffer = 250 KB or 1000 KB; initial half-full.
Low-delay settings: QSV async depth 1, no B/GPB frames, no lookahead,
medium preset, HRD off, GOP 1800. VP9 realtime, cpu-used 8, zero lag, 4 threads.

This build is deliberately unpatched. On the assistant computer its QSV encoder
reported "Invalid FrameType:0" with 250 KB: at the first frame in 4K and at the
first dynamic bitrate change in the short 1080p test. With 1000 KB, the short
4K CPU/upload tests passed including changes and decode. These are observations,
not prescribed outcomes for the GEEKOM. Both buffers are tested; retain failures.

Full local run: 6 successful encodes and decodes of 1500 frames, 6 failures at
4K/buffer250. QSV continuous 4K/buffer1000 followed the rate requests approximately;
scene cuts still exceeded the low target. VP9 encoded/decoded correctly, but its
bitrate did not follow the context changes in this FFmpeg wrapper. A successful
encode/decode result is not a bitrate-adaptation pass.

Limits: synthetic CPU-generated input; D3D11 mode includes CPU-to-GPU upload,
not zero-copy capture. Encoding is unpaced: 500 ms windows use media timestamps,
not network throughput. Submit-to-packet time excludes image generation/upload
and is not remote-desktop latency. Context bitrate fields are requests, not proof
of driver acceptance. Logs preserve backend diagnostics and actual packet sizes.
Decode checks frames, timestamps, dimensions, errors and B frames, not visual
quality or pixel identity. Software 4K may be slow. No runtime codec fallback
or peer negotiation is being tested by these independent processes.

Each child has a 330-second watchdog; failures do not stop subsequent tests.
PowerShell options: -Smoke (150 frames), -AdapterIndex N (default D3D11 index 0),
-TimeoutSeconds N (30..600). Adapter selection failures are reported, not replaced
silently by software. The FFmpeg runtime/driver details are recorded in stderr.

Libraries are local to this folder. LetsAssist 0.3.217 and system codecs are unchanged.
FFmpeg libraries: BtbN LGPL shared build n8.1.2-51-g7ba069f4f1, 2026-09-08.
Read THIRD-PARTY.txt and the included license files. No RustDesk code is included.
