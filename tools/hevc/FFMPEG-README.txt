LetsAssist FFmpeg/QSV Diagnostics v4 - Windows x64

Extract the entire ZIP, including the experiment folder, to a local folder.
Double-click Run-FFmpeg-Diagnostics.cmd. No installation or administrator access
is required. Keep the computer awake until the final Report message appears.
Allow approximately 20-35 minutes on the GEEKOM. Send the entire Reports folder,
including files from any failed tests.

This standalone tool tests 4K keyframe size. It generates grayscale images and
does not capture your desktop, connect to another computer, install drivers,
or change LetsAssist. No Intel SDK DLL is installed or bundled.

WHAT IS TESTED
Fourteen HEVC QSV runs compare medium and veryfast. Each preset uses seven profiles:
- Baseline: default frame-size limits and low-delay rate control.
- Maximum I-frame size of 125,000 bytes.
- Maximum I-frame size of 250,000 bytes.
- Low-delay rate control enabled.
- Maximum I-frame size of 125,000 bytes with low-delay rate control enabled.
- Maximum frame size of 125,000 bytes for all frames.
- Maximum frame size of 125,000 bytes with low-delay rate control enabled.

All profiles request low_power=1, a 250 KB rate-control buffer, and a separate
8 MiB output allocation. The larger allocation lets us measure unusually large
frames; it does not increase the rate-control buffer or set a transmitted budget.
Each run encodes 1,500 frames of continuous synthetic scrolling. Bitrate targets
are 2, 4, 1, 4, and 1 Mbps. IDRs are requested at frames 150 and 750, away from
bitrate changes. Frame-size limits remain fixed across all five phases.

A 125,000-byte packet represents one second of payload at 1 Mbps before overhead.
That calculation is not a latency guarantee or a recommended production budget.
Intel describes these limits as best effort and allows minor overshoots for
quality. An unspecified P/B-frame limit may inherit the I-frame limit; the actual
I-frame and P/B-frame limits are reported separately.

HOW TO READ THE RESULTS
The report separates requested controls, parameters passed to Intel, negotiated
parameters, and actual packet sizes. Independent CO2/CO3 readbacks run after
opening the encoder and after each bitrate reset. A missing or failed readback
means unknown, never assumed acceptance. Adjusted controls and cap exceedances
remain visible even when encoding, decoding, and recovery succeed.

A separate software decoder checks every frame and starts fresh at each requested
IDR. Quality measurements compare full-frame luminance and reference edges with
the exact synthetic source. Extra samples around the first and requested IDRs
show immediate quality and subsequent recovery. Central 512x256 PGM crop pairs
retain original pixels for reference/decoded comparison. These are not OCR,
real-desktop readability, or color-fidelity measurements.

B/GPB counts and observed output order are separate results. Some Intel drivers
keep GPB enabled despite the request to disable it. A clean decoder restart is
not a network-loss simulation. Rolling 100/500 ms bursts use nominal 30 fps
timestamps; encoding is unpaced and timing includes image generation and file I/O.

Each child process has a 330-second watchdog. Failures retain their evidence and
the suite continues. PowerShell options include -Smoke, -AdapterIndex N,
-TimeoutSeconds N, and -Controls for a selected subset. The default runs all tests.
See THIRD-PARTY.txt and experiment/BUILD-NOTES.txt for versions and licenses.
